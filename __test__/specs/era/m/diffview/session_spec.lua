require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local diffview = require("__test__.specs.era.m.diffview._support.diffview")
local fs = require("__test__.support.fs")
local git = require("__test__.support.git")
local Session = require("era.m.diffview.session")
local commits_action = require("era.m.diffview.view.commits.action")
local commits_view = require("era.m.diffview.view.commits.view")
local pane_filetree = require("era.m.diffview.pane.filetree")
local pane_sbs = require("era.m.diffview.pane.sbs")
local workspace_view = require("era.m.diffview.view.workspace.view")

---Types `keys` into a new window in the current tab that shows `bufnr`.
---@param bufnr                         integer
---@param keys                          string
---@return nil
local function type_into(bufnr, keys)
  vim.cmd("split")
  local winnr = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(winnr, bufnr)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
  vim.api.nvim_win_close(winnr, true)
end

---Previews `path` from Changes and waits until the preview shows it.
---@param session                       era.m.diffview.WorkspaceSession
---@param path                          string
---@param stage_type                    "staged"|"unstaged"
---@return nil
local function preview(session, path, stage_type)
  local entry = assert(session.state:find_entry(path, stage_type))
  t.await(stl.async.run_future(function()
    workspace_view.open_entry(session, entry)
  end))
end

---The window options a side-by-side window sets, as window `winnr` has them.
---@param winnr                         integer
---@return table<string, any>
local function winopts(winnr)
  local result = {} ---@type table<string, any>
  for _, name in ipairs({ "cursorbind", "diff", "foldcolumn", "foldenable", "foldmethod", "scrollbind", "winhighlight" }) do
    result[name] = vim.api.nvim_get_option_value(name, { win = winnr, scope = "local" })
  end
  return result
end

---The window options `bufnr` gets in a window of a new tab, as when the user opens it again.
---@param bufnr                         integer
---@return table<string, any>
local function winopts_reopened(bufnr)
  vim.cmd("tabnew")
  vim.api.nvim_win_set_buf(0, bufnr)
  local result = winopts(vim.api.nvim_get_current_win())
  vim.cmd("tabclose")
  return result
end

t:test("opening selects the first file in panel order and seeds the fold policy of the tab with the default", function()
  diffview.repository(t)
  local session = diffview.open_workspace(t)
  t.wait_until(function()
    return session.state:get_current_entry() ~= nil
  end, 10000, "first entry")

  -- a.txt sorts first, but Staged precedes Unstaged.
  t.assert_eq("c.txt", session.state:get_current_entry().filepath)
  t.assert_eq(session.layout.changes.staged.winnr, vim.api.nvim_get_current_win(), "the cursor starts in Staged")
  local fold_unchanged = dot.context.diffview.flag_fold_unchanges:snapshot()
  t.assert_eq(fold_unchanged, session:get_fold_unchanged(), "the tab folds")
  t.assert_eq(fold_unchanged, session.history:get_fold_unchanged(), "History folds with the tab")
end)

t:test("opening again returns to the workspace, and a log without a path opens its own tab", function()
  diffview.repository(t)
  local workspace = diffview.open_workspace(t)
  vim.cmd.tabfirst()
  t.assert_true(Session.open_workspace() == workspace, "the open workspace")
  t.assert_eq(workspace.tabnr, vim.api.nvim_get_current_tabpage(), "its tab")

  local log = diffview.open_log(t)
  t.assert_true(log.tabnr ~= workspace.tabnr, "the log has its own tab")
  vim.cmd.tabfirst()
  t.assert_true(Session.open_log() == log, "the same unfiltered log")
  t.assert_true(Session.workspace(workspace.tabnr) == workspace and Session.commits(log.tabnr) == log, "lookups")
end)

t:test("a workspace closes with its tab and releases History even when it is hidden", function()
  diffview.repository(t)
  local session = diffview.open_workspace(t)
  local history_bufnr = assert(session.layout.history.commits_bufnr)
  session:toggle_commits()
  t.assert_nil(session.layout.history.commits_winnr, "History hidden")

  vim.cmd.tabclose()
  t.assert_true(session.state:is_disposed(), "workspace state disposed")
  t.assert_true(session.history.state:is_disposed(), "History state disposed")
  t.assert_false(vim.api.nvim_buf_is_valid(history_bufnr), "History buffer released")
  t.assert_nil(Session.workspace(session.tabnr), "no session for the closed tab")
end)

t:test("a log closes with its tab", function()
  diffview.repository(t)
  local session = diffview.open_log(t, { path = "a.txt" })
  vim.cmd.tabclose()
  t.assert_true(session.state:is_disposed(), "state disposed")
  t.assert_nil(Session.commits(session.tabnr), "no session for the closed tab")
end)

t:test("a session whose tab closed unnoticed closes when it is looked up", function()
  diffview.repository(t)
  local log = diffview.open_log(t, { path = "a.txt" })
  vim.cmd("noautocmd tabclose")
  t.assert_false(log.state:is_disposed(), "the tab closed without TabClosed")

  local again = diffview.open_log(t, { path = "a.txt" })
  t.assert_true(log.state:is_disposed(), "the stale session closed")
  t.assert_true(again ~= log and vim.api.nvim_tabpage_is_valid(again.tabnr), "a new log")
end)

t:test("moving left from the left preview returns to Changes", function()
  diffview.repository(t)
  local session = diffview.open_workspace(t)
  vim.api.nvim_set_current_win(assert(session.layout.sbs_left_winnr))
  t.assert_false(session:navigate_window("l"), "other directions stay native")
  t.assert_true(session:navigate_window("h"), "handled")
  local current = vim.api.nvim_get_current_win()
  t.assert_true(
    current == session.layout.changes.staged.winnr or current == session.layout.changes.unstaged.winnr,
    "a Changes pane"
  )
  t.assert_false(session:navigate_window("h"), "from Changes it stays native")
end)

t:test("refreshing a workspace updates Changes and History together", function()
  diffview.repository(t)
  local session = diffview.open_workspace(t)
  local changes, history = 0, 0
  t:patch_table(session.state, "request_refresh", function()
    changes = changes + 1
  end)
  t:patch_table(require("era.m.diffview.view.commits.action"), "refresh", function(ctx)
    t.assert_true(ctx == session.history, "the session's History")
    history = history + 1
  end)

  session:refresh()
  t.assert_eq(1, changes, "Changes")
  t.assert_eq(1, history, "History")
end)

---Waits until the list panes of `bufnrs` have `line_counts` lines, pane by pane, as `shape` lays them out.
---@param bufnrs                        integer[]
---@param line_counts                   integer[]
---@param shape                         string
---@return nil
local function await_line_counts(bufnrs, line_counts, shape)
  t.wait_until(function()
    for index, bufnr in ipairs(bufnrs) do
      if vim.api.nvim_buf_line_count(bufnr) ~= line_counts[index] then return false end
    end
    return true
  end, 5000, shape)
end

t:test("t2 and t3 in Changes or History lay out both panes and refresh the tabline", function()
  diffview.panel_flags(t, "tree", true)
  local root = diffview.committed(t, { ["a/b/c.lua"] = { "base" } })
  fs.write(root .. "/a/b/c.lua", { "changed" })
  local session = diffview.open_workspace(t)
  local history = session.history
  t.await(stl.async.run_future(function()
    commits_action.__expand_commit__(history, history.state:get_commits()[1])
  end))
  local dirty = 0
  t:patch_table(dot.state.status.dirtier_tabline, "mark_dirty", function()
    dirty = dirty + 1
  end)
  local changes_bufnr = assert(session.layout.changes.unstaged.bufnr)
  local history_bufnr = assert(session.layout.history.commits_bufnr)
  local bufnrs = { changes_bufnr, history_bufnr }
  local marks = {} ---@type integer[]
  ---@param bufnr                       integer
  ---@param key                         string
  ---@return nil
  local function toggle(bufnr, key)
    local before = dirty
    assert(diffview.mapping(bufnr, key), key).callback()
    marks[#marks + 1] = dirty - before
  end

  -- Compact paths show a/b in one row; History lists the files under their commit.
  await_line_counts(bufnrs, { 2, 3 }, "the tree with compact paths")
  toggle(changes_bufnr, "t2")
  await_line_counts(bufnrs, { 1, 2 }, "the list after t2 in Changes")
  toggle(history_bufnr, "t2")
  await_line_counts(bufnrs, { 2, 3 }, "the tree after t2 in History")
  toggle(changes_bufnr, "t3")
  await_line_counts(bufnrs, { 3, 4 }, "full paths after t3 in Changes")
  toggle(history_bufnr, "t3")
  await_line_counts(bufnrs, { 2, 3 }, "compact paths after t3 in History")
  t.assert_eq("1,1,1,1", table.concat(marks, ","), "each toggle marks the tabline for a redraw")
end)

t:test("t2 and t3 in the Filetree of layout 5 lay it out at once", function()
  diffview.panel_flags(t, "tree", true)
  diffview.committed(t, { ["a/b/c.lua"] = { "base" } })
  local session = diffview.open_log(t, { layout = 5 })
  commits_action.__select_commit_for_filetree__(session, session.state:get_commits()[1])
  local filetree_bufnr = assert(session.layout.filetree_bufnr)
  local bufnrs = { filetree_bufnr }

  await_line_counts(bufnrs, { 2 }, "the tree with compact paths")
  assert(diffview.mapping(filetree_bufnr, "t2")).callback()
  await_line_counts(bufnrs, { 1 }, "the list after t2")
  assert(diffview.mapping(filetree_bufnr, "t2")).callback()
  await_line_counts(bufnrs, { 2 }, "the tree after t2 again")
  assert(diffview.mapping(filetree_bufnr, "t3")).callback()
  await_line_counts(bufnrs, { 3 }, "full paths after t3")
end)

t:test("t2 and t3 in the Commits pane of layout 1 lay it out at once", function()
  diffview.panel_flags(t, "tree", true)
  diffview.committed(t, { ["a/b/c.lua"] = { "base" } })
  local session = diffview.open_log(t, { layout = 1 })
  t.await(stl.async.run_future(function()
    commits_action.__expand_commit__(session, session.state:get_commits()[1])
  end))
  local commits_bufnr = assert(session.layout.commits_bufnr)
  local bufnrs = { commits_bufnr }

  -- The commit lists its files under it; compact paths show a/b in one row.
  await_line_counts(bufnrs, { 3 }, "the tree with compact paths")
  assert(diffview.mapping(commits_bufnr, "t2")).callback()
  await_line_counts(bufnrs, { 2 }, "the list after t2")
  assert(diffview.mapping(commits_bufnr, "t2")).callback()
  await_line_counts(bufnrs, { 3 }, "the tree after t2 again")
  assert(diffview.mapping(commits_bufnr, "t3")).callback()
  await_line_counts(bufnrs, { 4 }, "full paths after t3")
end)

---Waits until the Filetree of `session` has `line_count` lines and lists `paths`, the files of its rows joined by commas,
---as `shape` lays them out.
---@param session                       era.m.diffview.CommitsSession
---@param paths                         string
---@param line_count                    integer
---@param shape                         string
---@return nil
local function await_filetree(session, paths, line_count, shape)
  local bufnr = assert(session.layout.filetree_bufnr)
  t.wait_until(function()
    local listed = {} ---@type string[]
    for lnum = 1, vim.api.nvim_buf_line_count(bufnr) do
      local entry = pane_filetree.get_entry_at_line(bufnr, lnum)
      if entry then listed[#listed + 1] = entry.filepath end
    end
    return vim.api.nvim_buf_line_count(bufnr) == line_count and table.concat(listed, ",") == paths
  end, 5000, shape)
end

---A log in layout 5 of a repository whose base commit adds a/b/c.lua and whose newest commit, the current one, adds
---x.txt.
---@return era.m.diffview.CommitsSession
local function filetree_log()
  diffview.panel_flags(t, "tree", true)
  local root = diffview.committed(t, { ["a/b/c.lua"] = { "base" } })
  fs.write(root .. "/x.txt", { "newest" })
  git.commit(root, "newest")
  return diffview.open_log(t, { layout = 5 })
end

t:test("t2, <C-j> and <C-k> in the Filetree of layout 5 list the files of the current commit", function()
  local session = filetree_log()
  local filetree_bufnr = assert(session.layout.filetree_bufnr)

  -- No selection has loaded the files of the current commit yet.
  assert(diffview.mapping(filetree_bufnr, "t2")).callback()
  await_filetree(session, "x.txt", 1, "the files of the newest commit in the list after t2")
  assert(diffview.mapping(filetree_bufnr, "<C-j>")).callback()
  await_filetree(session, "a/b/c.lua", 1, "the files of the base commit in the list")
  assert(diffview.mapping(filetree_bufnr, "t2")).callback()
  await_filetree(session, "a/b/c.lua", 2, "the files of the base commit in the tree with compact paths after t2")
  assert(diffview.mapping(filetree_bufnr, "<C-k>")).callback()
  await_filetree(session, "x.txt", 1, "the files of the newest commit again")
end)

t:test("g/ in layout 5 lists the files of the commit it finds in the Filetree", function()
  local session = filetree_log()
  local dirty = 0
  t:patch_table(dot.state.status.dirtier_tabline, "mark_dirty", function()
    dirty = dirty + 1
  end)
  t:patch_table(vim.ui, "input", function(_, on_confirm)
    on_confirm("base")
  end)

  assert(diffview.mapping(assert(session.layout.commits_bufnr), "g/")).callback()
  await_filetree(session, "a/b/c.lua", 2, "the files of the base commit")
  -- The search marks the tabline last, once it has moved the cursor to the commit.
  t.wait_until(function()
    return dirty > 0
  end, 5000, "the finished search")
end)

t:test("Git index events refresh Changes only when stale, and broader events always", function()
  diffview.repository(t)
  local session = diffview.open_workspace(t)
  local forced, checks = 0, 0
  t:patch_table(session.state, "request_refresh", function()
    forced = forced + 1
  end)
  t:patch_table(session.state, "request_refresh_if_stale", function()
    checks = checks + 1
  end)

  era.m.git.state.o_refreshed:next({ change_scope = "index", generation = 1000 })
  t.drain()
  t.assert_eq(1, checks, "an index event checks the snapshot")
  t.assert_eq(0, forced, "an index event does not force")

  era.m.git.state.o_refreshed:next({ change_scope = "unknown", generation = 1001 })
  t.drain()
  t.assert_eq(1, checks, "a broader event skips the identity check")
  t.assert_eq(1, forced, "a broader event refreshes")
end)

t:test("closing stops Git events before the refresh owner goes", function()
  diffview.repository(t)
  local session = diffview.open_workspace(t)
  local requests = 0
  for _, name in ipairs({ "request_refresh", "request_refresh_if_stale" }) do
    t:patch_table(session.state, name, function()
      requests = requests + 1
    end)
  end

  session:close()
  era.m.git.state.o_refreshed:next({ change_scope = "unknown", generation = 2000 })
  t.drain()
  t.assert_eq(0, requests)
end)

t:test("History and Changes previews hand the shared panes to the latest one", function()
  diffview.repository(t)
  local session = diffview.open_workspace(t)
  local changes, history = {}, {} ---@type table[], table[]
  t:patch_table(pane_sbs, "open_diff_entry", function(opts)
    changes[#changes + 1] = opts
  end)
  t:patch_table(pane_sbs, "open_commit_entry", function(opts)
    history[#history + 1] = opts
  end)
  local commit = session.history.state:get_commits()[1]

  workspace_view.open_entry(session, { filepath = "a.txt", stage_type = "unstaged", status = "M" })
  commits_view.open_entry(session.history, commit, { filepath = "b.txt", status = "A" })
  t.assert_false(changes[1].is_current(), "History supersedes Changes")
  t.assert_true(history[1].is_current(), "History owns the shared preview")
  t.assert_eq("history", session.layout.preview_source)

  workspace_view.open_entry(session, { filepath = "a.txt", stage_type = "unstaged", status = "M" })
  t.assert_false(history[1].is_current(), "Changes supersede History")
  t.assert_true(changes[2].is_current(), "Changes own the shared preview")
  t.assert_eq("changes", session.layout.preview_source)

  session:close()
  t.assert_false(changes[2].is_current(), "a closed session owns no preview")
end)

t:test("fold keys in Changes, History and the preview share one policy, which every selection applies", function()
  local default = dot.context.diffview.flag_fold_unchanges
  local initial = default:snapshot() ---@type boolean
  t:defer(function()
    default:next(initial)
  end)
  default:next(true)
  ---Forty lines with `edited` changed, so the unchanged lines around it fold.
  ---@param edited                      ?integer
  ---@return string[]
  local function lines(edited)
    local result = {} ---@type string[]
    for lnum = 1, 40 do
      result[lnum] = lnum == edited and "edited" or ("line " .. lnum)
    end
    return result
  end
  local root = diffview.committed(t, { ["f.txt"] = lines() })
  fs.write(root .. "/f.txt", lines(20))
  git.run(root, { "commit", "-qam", "second" })
  fs.write(root .. "/f.txt", lines(5))
  local session = diffview.open_workspace(t)
  local history = session.history
  local commit = history.state:get_commits()[1]
  t.await(stl.async.run_future(function()
    commits_action.__expand_commit__(history, commit)
  end))
  local changes_bufnr = assert(session.layout.changes.unstaged.bufnr)
  local history_bufnr = assert(session.layout.history.commits_bufnr)

  ---Previews the commit's f.txt from History.
  ---@return nil
  local function select_history()
    t.await(stl.async.run_future(function()
      commits_view.open_entry(history, commit, assert(commit.files[1]))
    end))
  end
  ---Presses `key` in the preview, as its shared mapping resolves it in this tab.
  ---@param key                         string
  ---@return nil
  local function press_in_preview(key)
    for _, keymap in ipairs(session:sbs_keymaps()) do
      if keymap.key == key then return keymap.callback() end
    end
    error("no preview key " .. key)
  end
  ---Whether the preview folds unchanged lines once the fold work it scheduled has run.
  ---@return boolean
  local function folded()
    t.drain()
    t.drain()
    local levels = {} ---@type integer[]
    for _, winnr in ipairs({ session.layout.sbs_left_winnr, session.layout.sbs_right_winnr }) do
      levels[#levels + 1] = vim.api.nvim_get_option_value("foldlevel", { win = winnr, scope = "local" })
    end
    t.assert_eq(levels[1] == 0, levels[2] == 0, "both sides fold alike")
    return levels[1] == 0
  end

  select_history()
  t.assert_true(folded(), "History shows the default")
  assert(diffview.mapping(changes_bufnr, "tz")).callback()
  t.assert_false(default:snapshot(), "tz in Changes flips the default")
  t.assert_false(folded(), "tz in Changes applies to the History preview")
  select_history()
  t.assert_false(folded(), "History selects with the policy tz in Changes set")

  assert(diffview.mapping(history_bufnr, "zM")).callback()
  select_history()
  t.assert_true(folded(), "History selects with the policy zM in History set, not with the default")
  preview(session, "f.txt", "unstaged")
  t.assert_true(folded(), "Changes select with the policy zM in History set")
  t.assert_false(default:snapshot(), "zM keeps the default")

  press_in_preview("zR")
  select_history()
  t.assert_false(folded(), "History selects with the policy zR in the preview set")
  press_in_preview("tz")
  t.assert_true(default:snapshot(), "tz in the History preview flips the default")
  preview(session, "f.txt", "unstaged")
  t.assert_true(folded(), "Changes select with the policy tz in the History preview set")
end)

t:test("each tab copies the default fold policy when it opens, and its fold keys leave the other tabs alone", function()
  local default = dot.context.diffview.flag_fold_unchanges
  local initial = default:snapshot() ---@type boolean
  t:defer(function()
    default:next(initial)
  end)
  diffview.repository(t)
  default:next(false)
  local workspace = diffview.open_workspace(t)
  default:next(true)
  local log = diffview.open_log(t, { layout = 1 })
  t.assert_eq(false, workspace:get_fold_unchanged(), "the workspace copies the default it opened with")
  t.assert_eq(true, log:get_fold_unchanged(), "the log copies the default it opened with")

  assert(diffview.mapping(assert(workspace.layout.changes.unstaged.bufnr), "zM")).callback()
  t.assert_eq(true, workspace:get_fold_unchanged(), "zM closes the folds of the workspace")
  t.assert_eq(true, log:get_fold_unchanged(), "zM in the workspace leaves the log")
  assert(diffview.mapping(assert(log.layout.commits_bufnr), "zR")).callback()
  t.assert_eq(false, log:get_fold_unchanged(), "zR opens the folds of the log")
  t.assert_eq(true, workspace:get_fold_unchanged(), "zR in the log leaves the workspace")
end)

t:test("previews take the filetype of their file without turning on filetype detection", function()
  local root = diffview.repository(t)
  vim.fn.writefile({ "return 1" }, root .. "/x.lua")
  git.run(root, { "add", "x.lua" })
  local session = diffview.open_workspace(t)
  local function detection()
    return vim.fn.execute("filetype"):match("detection:(%u+)")
  end
  -- A spec process starts without detection; no preview in this file may have turned it on.
  t.assert_eq("OFF", detection(), "filetype detection before")

  preview(session, "x.lua", "staged")
  t.wait_until(function()
    return vim.bo[vim.api.nvim_win_get_buf(session.layout.sbs_right_winnr)].filetype == "lua"
  end, 5000, "the x.lua preview is Lua")
  t.assert_eq("OFF", detection(), "filetype detection after")
end)

t:test("a log keeps only its latest preview", function()
  diffview.repository(t)
  local session = diffview.open_log(t, { layout = 1 })
  local requests = {} ---@type table[]
  t:patch_table(pane_sbs, "open_commit_entry", function(opts)
    requests[#requests + 1] = opts
  end)
  local commit = session.state:get_commits()[1]

  commits_view.open_entry(session, commit, { filepath = "a.txt", status = "A" })
  commits_view.open_entry(session, commit, { filepath = "b.txt", status = "A" })
  t.assert_false(requests[1].is_current(), "the earlier preview")
  t.assert_true(requests[2].is_current(), "the latest preview")

  session:close()
  t.assert_false(requests[2].is_current(), "a closed session owns no preview")
end)

t:test("shared side-by-side mappings run the keymap of the current tab's session", function()
  diffview.repository(t)
  local workspace = diffview.open_workspace(t)
  local log = diffview.open_log(t, { layout = 1 })
  local calls = {} ---@type string[]
  t:patch_table(require("era.m.diffview.view.workspace.action"), "goto_next_entry", function()
    calls[#calls + 1] = "workspace"
  end)
  t:patch_table(require("era.m.diffview.view.commits.action"), "goto_next_commit", function()
    calls[#calls + 1] = "log"
  end)
  -- A preview buffer is shared by the tabs that show it, so it carries the mappings of both.
  local bufnr = t:buffer()
  workspace:setup_sbs(bufnr)
  log:setup_sbs(bufnr)

  vim.api.nvim_set_current_tabpage(workspace.tabnr)
  type_into(bufnr, "<C-j>")
  vim.api.nvim_set_current_tabpage(log.tabnr)
  type_into(bufnr, "<C-j>")
  t.assert_eq("workspace,log", table.concat(calls, ","))
end)

t:test("shared side-by-side mappings keep counts for handled and fallback keys", function()
  diffview.repository(t)
  local session = diffview.open_workspace(t)
  local handled_count = nil ---@type integer|nil
  t:patch_table(require("era.m.diffview.view.workspace.keymap"), "gen_sbs", function(ctx)
    if ctx.layout.preview_source == "history" then return {} end
    -- stylua: ignore
    return { { modes = { "n" }, key = "P", desc = "count probe", callback = function() handled_count = vim.v.count end } }
  end)
  local bufnr = t:buffer({ "a" })
  local register, register_type = vim.fn.getreg('"'), vim.fn.getregtype('"')
  t:defer(function()
    vim.fn.setreg('"', register, register_type)
  end)
  vim.fn.setreg('"', "x", "v")
  session:setup_sbs(bufnr)

  type_into(bufnr, "4P")
  t.assert_eq(4, handled_count, "the handled mapping sees the count")
  t.assert_eq("a", vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1], "a handled key does not fall back")

  session.layout.preview_source = "history"
  type_into(bufnr, "3P")
  t.assert_eq("xxxa", vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1], "the fallback keeps the native count")
end)

t:test("help on a shared side-by-side buffer lists the keys of the current tab's session", function()
  diffview.repository(t)
  local workspace = diffview.open_workspace(t)
  local log = diffview.open_log(t, { layout = 1 })
  local bufnr = t:buffer()
  workspace:setup_sbs(bufnr)
  log:setup_sbs(bufnr)
  vim.keymap.set("n", "zx", function() end, { buf = bufnr, desc = "probe: own" })
  local keysheet = require("era.view.keysheet")
  local for_buffer = keysheet.for_buffer
  local listed = {} ---@type string[]
  t:patch_table(keysheet, "for_buffer", function(props)
    local keys = {} ---@type table<string, true>
    for _, keymap in ipairs(for_buffer(props)._sections[1].keymaps) do
      keys[keymap.key] = true
    end
    -- `]p` is a workspace key, `P` a log one.
    listed[#listed + 1] = table.concat(
      vim.tbl_map(function(key)
        return keys[key] and key or "-"
      end, { "]p", "P", "zx" }),
      " "
    )
    return { open = function() end }
  end)

  vim.api.nvim_set_current_tabpage(workspace.tabnr)
  type_into(bufnr, "g?")
  vim.api.nvim_set_current_tabpage(log.tabnr)
  type_into(bufnr, "g?")
  t.assert_same({ "]p - zx", "- P zx" }, listed, "each lists its own keys and those of the buffer")
end)

t:test("resizing Changes renders them again and remembers the width until the session closes", function()
  diffview.repository(t)
  local session = diffview.open_workspace(t)
  local widths, renders = {}, 0 ---@type integer[], integer
  t:patch_table(dot.context.diffview.panel_width, "next", function(_, width)
    widths[#widths + 1] = width
  end)
  local render = workspace_view.render_changes
  t:patch_table(workspace_view, "render_changes", function(...)
    renders = renders + 1
    return render(...)
  end)

  local staged = assert(session.layout.changes.staged.winnr)
  vim.api.nvim_win_resize(staged, vim.api.nvim_win_get_width(staged) - 4, -1)
  vim.api.nvim_exec_autocmds("WinResized", {})
  t.assert_eq(1, renders, "render")
  t.assert_same({ vim.api.nvim_win_get_width(staged) }, widths, "remembered width")

  session:close()
  vim.api.nvim_exec_autocmds("WinResized", {})
  t.assert_eq(1, renders, "a closed session no longer watches")
end)

t:test("a working-tree file has the side-by-side mappings only while the cursor is on it in the preview", function()
  local root = diffview.repository(t)
  vim.cmd.edit({ root .. "/a.txt", magic = { file = false } })
  local home, bufnr = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  t:defer(function()
    if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
  end)
  local session = diffview.open_workspace(t)
  local right = assert(session.layout.sbs_right_winnr)

  preview(session, "a.txt", "unstaged")
  t.assert_eq(bufnr, vim.api.nvim_win_get_buf(right), "the preview shows the user's a.txt")
  t.assert_nil(diffview.mapping(bufnr, "<C-j>"), "the cursor is in Changes")
  vim.api.nvim_set_current_win(right)
  t.assert_true(diffview.mapping(bufnr, "<C-j>") ~= nil, "the cursor is on a.txt in the preview")
  vim.api.nvim_set_current_win(home)
  t.assert_nil(diffview.mapping(bufnr, "<C-j>"), "the user's own window on a.txt")

  vim.api.nvim_set_current_win(right)
  preview(session, "c.txt", "staged")
  t.assert_nil(diffview.mapping(bufnr, "<C-j>"), "the preview moved on under the cursor")
  preview(session, "a.txt", "unstaged")
  t.assert_true(diffview.mapping(bufnr, "<C-j>") ~= nil, "the preview came back under the cursor")
  session:close()
  t.assert_nil(diffview.mapping(bufnr, "<C-j>"), "the session closed")
end)

t:test("a working-tree file keeps its own mappings through the preview", function()
  local root = diffview.repository(t)
  vim.cmd.edit({ root .. "/a.txt", magic = { file = false } })
  local bufnr = vim.api.nvim_get_current_buf()
  t:defer(function()
    if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
  end)
  vim.keymap.set("n", "<C-j>", "<Nop>", { buf = bufnr, desc = "mine" })
  local session = diffview.open_workspace(t)

  preview(session, "a.txt", "unstaged")
  vim.api.nvim_set_current_win(assert(session.layout.sbs_right_winnr))
  t.assert_eq("mine", assert(diffview.mapping(bufnr, "<C-j>")).desc, "while lent the other keys")
  t.assert_true(diffview.mapping(bufnr, "gs") ~= nil, "the other keys are lent")
  session:close()
  t.assert_eq("mine", assert(diffview.mapping(bufnr, "<C-j>")).desc, "after taking them back")
  t.assert_nil(diffview.mapping(bufnr, "gs"), "taken back")
end)

t:test("a working-tree file leaves the preview with its own window options", function()
  local root = diffview.repository(t)
  vim.cmd.edit({ root .. "/a.txt", magic = { file = false } })
  local bufnr = vim.api.nvim_get_current_buf()
  t:defer(function()
    if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
  end)
  local own = winopts(vim.api.nvim_get_current_win())
  local session = diffview.open_workspace(t)

  preview(session, "a.txt", "unstaged")
  t.drain()
  t.assert_true(winopts(assert(session.layout.sbs_right_winnr)).scrollbind, "a diff side while previewed")
  preview(session, "c.txt", "staged")
  t.assert_same(own, winopts_reopened(bufnr), "after the preview moved on")

  preview(session, "a.txt", "unstaged")
  t.drain()
  session:close()
  t.assert_same(own, winopts_reopened(bufnr), "after the session closed")

  local again = diffview.open_workspace(t)
  preview(again, "a.txt", "unstaged")
  t.drain()
  vim.api.nvim_set_current_tabpage(again.tabnr)
  vim.cmd("tabclose")
  t.assert_same(own, winopts_reopened(bufnr), "after its tab closed")
end)

-- Closing the only tab leaves the tab open, so this case runs last.
t:test("a session closed on the last tab is no longer found", function()
  diffview.repository(t)
  local session = diffview.open_workspace(t)
  vim.cmd("tabonly")
  session:close()
  t.assert_true(vim.api.nvim_tabpage_is_valid(session.tabnr), "the last tab stays")
  t.assert_nil(Session.current(), "no session")
end)

t:test("a session closing in the last tab leaves a window that shows other buffers again", function()
  diffview.repository(t)
  local function sidebar_only()
    local session = diffview.open_workspace(t)
    for _, winnr in ipairs({ session.layout.sbs_left_winnr, session.layout.sbs_right_winnr }) do
      vim.api.nvim_win_close(winnr, true)
    end
    return session
  end
  t:defer(function()
    local in_place = dot.state.maximized.get_in_place()
    if in_place ~= nil then dot.state.maximized.dispose_in_place(in_place) end
  end)
  for _, case in ipairs({
    {
      "commits and files",
      function()
        local session = diffview.open_log(t, { layout = 5 })
        return session, assert(session.layout.filetree_winnr)
      end,
    },
    {
      "sidebar alone",
      function()
        local session = sidebar_only()
        return session, assert(session.layout.history.commits_winnr)
      end,
    },
  }) do
    local label, session, pane_winnr = case[1], case[2]()
    vim.cmd.tabonly()
    vim.api.nvim_set_current_win(pane_winnr)
    dot.state.status.set_winnr_command(pane_winnr)
    era.m.maximize.toggle()
    session:close()
    -- Which pane window is left varies: disposing History closes its window once its view is bound, and the
    -- Changes trees dispose in no fixed order.
    local winnr = vim.api.nvim_get_current_win()
    t.assert_nil(dot.state.maximized.get_in_place(), label .. ": the maximize ended")
    t.assert_false(vim.wo[winnr].winfixbuf, label .. ": the last window is free")
    t.assert_true(dot.win.is_sourcefile(winnr), label .. ": a source file window")
    t.assert_true(assert(dot.win.resolve(winnr, false)).history ~= nil, label .. ": with a buffer history")
    local bufnr = t:buffer()
    vim.api.nvim_win_set_buf(winnr, bufnr)
    t.assert_eq(bufnr, vim.api.nvim_win_get_buf(winnr), label)
  end
end)

t:run()

require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local diffview = require("__test__.specs.era.m.diffview._support.diffview")
local git = require("__test__.support.git")
local Session = require("era.m.diffview.session")
local commits_view = require("era.m.diffview.view.commits.view")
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

t:test("opening selects the first file in panel order and seeds both states with the default folds", function()
  diffview.repository(t)
  local session = diffview.open_workspace(t)
  t.wait_until(function()
    return session.state:get_current_entry() ~= nil
  end, 10000, "first entry")

  -- a.txt sorts first, but Staged precedes Unstaged.
  t.assert_eq("c.txt", session.state:get_current_entry().filepath)
  t.assert_eq(session.layout.changes.staged.winnr, vim.api.nvim_get_current_win(), "the cursor starts in Staged")
  local fold_unchanged = dot.context.diffview.flag_fold_unchanges:snapshot()
  t.assert_eq(fold_unchanged, session.state:get_fold_unchanged(), "workspace folds")
  t.assert_eq(fold_unchanged, session.history.state:get_fold_unchanged(), "History folds")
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
  t.assert_true(session:is_closed(), "session closed")
  t.assert_true(session.state:is_disposed(), "workspace state disposed")
  t.assert_true(session.history.state:is_disposed(), "History state disposed")
  t.assert_false(vim.api.nvim_buf_is_valid(history_bufnr), "History buffer released")
  t.assert_nil(Session.workspace(session.tabnr), "no session for the closed tab")
end)

t:test("a log closes with its tab", function()
  diffview.repository(t)
  local session = diffview.open_log(t, { path = "a.txt" })
  vim.cmd.tabclose()
  t.assert_true(session:is_closed(), "session closed")
  t.assert_true(session.state:is_disposed(), "state disposed")
  t.assert_nil(Session.commits(session.tabnr), "no session for the closed tab")
end)

t:test("a session whose tab closed unnoticed closes when it is looked up", function()
  diffview.repository(t)
  local log = diffview.open_log(t, { path = "a.txt" })
  vim.cmd("noautocmd tabclose")
  t.assert_false(log:is_closed(), "the tab closed without TabClosed")

  local again = diffview.open_log(t, { path = "a.txt" })
  t.assert_true(log:is_closed(), "the stale session closed")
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
    if ctx.layout.preview_source == "history" then
      return {}
    end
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
    if vim.api.nvim_buf_is_valid(bufnr) then
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end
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
    if vim.api.nvim_buf_is_valid(bufnr) then
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end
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
    if vim.api.nvim_buf_is_valid(bufnr) then
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end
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
    if in_place ~= nil then
      dot.state.maximized.dispose_in_place(in_place)
    end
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

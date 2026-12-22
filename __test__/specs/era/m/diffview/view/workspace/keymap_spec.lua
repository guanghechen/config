require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local diffview = require("__test__.specs.era.m.diffview._support.diffview")
local keymap = require("era.m.diffview.view.workspace.keymap")

---@param keymaps                       stl.t.IKeymap[]
---@param key                           string
---@param mode                          ?string
---@return stl.t.IKeymap|nil
local function find(keymaps, key, mode)
  for _, mapping in ipairs(keymaps) do
    if mapping.key == key and (mode == nil or vim.list_contains(mapping.modes, mode)) then
      return mapping
    end
  end
end

---Both Changes buffers, as the workspace layout holds them; the case deletes them.
---@return era.m.diffview.view.workspace.IContext
local function changes_context()
  return diffview.workspace_context({
    layout = {
      changes = {
        staged = { stage_type = "staged", bufnr = t:buffer() },
        unstaged = { stage_type = "unstaged", bufnr = t:buffer() },
      },
    },
  })
end

---Asserts that both Changes buffers map `keys` in Normal mode.
---@param ctx                           era.m.diffview.view.workspace.IContext
---@param keys                          string[]
---@return nil
local function assert_installed(ctx, keys)
  for _, pane in ipairs({ ctx.layout.changes.staged, ctx.layout.changes.unstaged }) do
    local mapped = {} ---@type table<string, boolean>
    for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(pane.bufnr, "n")) do
      mapped[mapping.lhs] = true
    end
    for _, key in ipairs(keys) do
      t.assert_true(mapped[key], key .. " installed in " .. pane.stage_type)
    end
  end
end

t:test("side-by-side gs and gu stage and unstage the whole file, and both Changes buffers map them", function()
  local action, calls = diffview.recorder()
  local sbs = keymap.gen_sbs(diffview.workspace_context({ layout = {} }), action, diffview.recorder())
  assert(find(sbs, "gs")).callback()
  assert(find(sbs, "gu")).callback()
  t.assert_eq("stage,unstage", diffview.names(calls))

  local ctx = changes_context()
  keymap.setup_changes(ctx, action)
  assert_installed(ctx, { "gs", "gu" })
end)

t:test("side-by-side keys expose workspace mutations only for a Changes preview", function()
  local action, calls = diffview.recorder()
  local history_action, history_calls = diffview.recorder()
  local history = diffview.commits_context({})
  local ctx = diffview.workspace_context({ layout = { preview_source = "history" }, history = history })

  local for_history = keymap.gen_sbs(ctx, action, history_action)
  t.assert_nil(find(for_history, "gs"), "History preview excludes workspace mutation")
  assert(find(for_history, "<C-j>")).callback()
  t.assert_eq("goto_next_commit", diffview.names(history_calls), "History navigation")
  t.assert_true(history_calls[1].args[1] == history, "History context")

  ctx.layout.preview_source = "changes"
  local for_changes = keymap.gen_sbs(ctx, action, history_action)
  assert(find(for_changes, "gs")).callback()
  assert(find(for_changes, "<C-j>")).callback()
  t.assert_eq("stage,goto_next_entry", diffview.names(calls), "Changes preview")
end)

t:test("normal ghu unstages at the cursor and visual ghu the selected lines", function()
  local ranges = {} ---@type table[]
  local action = {
    unstage_hunk = function(_, range)
      ranges[#ranges + 1] = range or {}
      return stl.c.Future.resolve({ ok = true })
    end,
  }
  t:patch_table(stl.nvim.buf, "retrieve_visual_lnum_range", function()
    return 4, 6
  end)

  local sbs = keymap.gen_sbs(diffview.workspace_context({ layout = {} }), action, diffview.recorder())
  assert(find(sbs, "ghu", "n")).callback()
  assert(find(sbs, "ghu", "x")).callback()
  t.assert_eq(0, #ranges[1], "normal cursor range")
  t.assert_eq(4, ranges[2][1], "visual start")
  t.assert_eq(6, ranges[2][2], "visual end")
end)

t:test("visual ghu exits only after a successful unstage", function()
  local resolve_unstage = nil ---@type (fun(result: table): nil)|nil
  local action = {
    unstage_hunk = function()
      local future, resolve = stl.c.Future.new_with_resolver()
      resolve_unstage = resolve
      return future
    end,
  }
  t:patch_table(stl.nvim.buf, "retrieve_visual_lnum_range", function()
    return 1, 1
  end)
  local visual =
    assert(find(keymap.gen_sbs(diffview.workspace_context({ layout = {} }), action, diffview.recorder()), "ghu", "x"))

  local test_bufnr = t:buffer({ "one", "two" }, { current = true })

  vim.cmd("normal! V")
  visual.callback()
  t.assert_eq("V", vim.fn.mode(), "selection while pending")
  assert(resolve_unstage)({ ok = true })
  t.assert_eq("n", vim.fn.mode(), "selection cleared after success")

  vim.cmd("normal! V")
  visual.callback()
  assert(resolve_unstage)({ ok = false, err = "failed" })
  t.assert_eq("V", vim.fn.mode(), "selection retained after failure")
  vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)

  vim.cmd("normal! ggV")
  visual.callback()
  vim.cmd("normal! j")
  vim.api.nvim_exec_autocmds("CursorMoved", { buf = test_bufnr })
  vim.cmd("normal! k")
  assert(resolve_unstage)({ ok = true })
  t.assert_eq("V", vim.fn.mode(), "changed then restored selection retained after success")
  vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)

  vim.cmd("normal! V")
  visual.callback()
  local resolve_older_unstage = assert(resolve_unstage)
  visual.callback()
  local resolve_newer_unstage = assert(resolve_unstage)
  resolve_older_unstage({ ok = true })
  t.assert_eq("V", vim.fn.mode(), "older unstage keeps newer selection")
  resolve_newer_unstage({ ok = true })
  t.assert_eq("n", vim.fn.mode(), "newer unstage clears unchanged selection")
end)

t:test("fold keys control the current view while tz changes the default", function()
  local action, calls = diffview.recorder()
  local ctx = diffview.workspace_context({ layout = {} })
  local changes = keymap.gen_changes(ctx, action)
  local sbs = keymap.gen_sbs(ctx, action, diffview.recorder())
  for _, key in ipairs({ "zR", "zM", "zO", "zC", "tz", "tu" }) do
    assert(find(changes, key), "Changes " .. key).callback()
  end
  for _, key in ipairs({ "zR", "zM", "zO", "zC" }) do
    assert(find(sbs, key), "side-by-side " .. key).callback()
  end
  t.assert_eq(
    "open_all_folds,close_all_folds,open_all_folds,close_all_folds,toggle_default_folds,toggle_untracked,"
      .. "open_all_folds,close_all_folds,open_all_folds,close_all_folds",
    diffview.names(calls),
    "workspace fold commands"
  )
end)

t:test("Changes keys scroll the window under the mouse, and side-by-side buffers keep the wheel", function()
  local action, calls = diffview.recorder()
  local ctx = diffview.workspace_context({ layout = {} })
  local changes = keymap.gen_changes(ctx, action)
  assert(find(changes, "<ScrollWheelDown>")).callback()
  assert(find(changes, "<ScrollWheelUp>")).callback()
  t.assert_nil(find(changes, "<C-d>"), "keyboard down")
  t.assert_nil(find(changes, "<C-u>"), "keyboard up")
  t.assert_eq("down,up", calls[1].args[1] .. "," .. calls[2].args[1], "scroll directions")

  local sbs = keymap.gen_sbs(ctx, action, diffview.recorder())
  t.assert_nil(find(sbs, "<ScrollWheelDown>"), "side-by-side wheel down")
  t.assert_nil(find(sbs, "<ScrollWheelUp>"), "side-by-side wheel up")

  -- A preview buffer carries the side-by-side keys of every view that shows it.
  local shared_bufnr = t:buffer()
  local sbs_keymap = require("era.m.diffview.view.sbs_keymap")
  local commits_keymap = require("era.m.diffview.view.commits.keymap")
  local function unresolved()
    return nil
  end
  sbs_keymap.setup(sbs, shared_bufnr, unresolved)
  sbs_keymap.setup(commits_keymap.gen_sbs(diffview.commits_context({}), diffview.recorder()), shared_bufnr, unresolved)
  t.assert_nil(diffview.mapping(shared_bufnr, "<ScrollWheelDown>"), "shared side-by-side wheel mapping")
end)

t:test("History keys exclude standalone layout controls", function()
  local keymaps =
    keymap.gen_history(diffview.workspace_context({ history = {} }), diffview.recorder(), diffview.recorder())
  t.assert_true(find(keymaps, "K") ~= nil, "History details")
  t.assert_true(find(keymaps, "yy") ~= nil, "History commit hash")
  for _, key in ipairs({ "P", "p1", "p2", "p3", "p4", "p5", "pp" }) do
    t.assert_nil(find(keymaps, key), "standalone layout key " .. key)
  end
end)

t:test("sidebar panes map z; and pane switching and keep <Tab> inert, and side-by-side keeps the global z;", function()
  local action, calls = diffview.recorder()
  local ctx = diffview.workspace_context({ layout = {}, history = {} })
  local changes, history = keymap.gen_changes(ctx, action), keymap.gen_history(ctx, action, diffview.recorder())
  for _, mode in ipairs({ "n", "x" }) do
    assert(find(changes, "z;", mode), "Changes z; in " .. mode).callback()
    assert(find(history, "z;", mode), "History z; in " .. mode).callback()
  end
  for _, mapping in ipairs({ find(changes, "]p"), find(changes, "[p"), find(history, "]p"), find(history, "[p") }) do
    mapping.callback()
  end
  t.assert_eq(
    string.rep("toggle_immersive,", 4) .. string.rep("cycle_sidebar,", 3) .. "cycle_sidebar",
    diffview.names(calls)
  )
  t.assert_same({ 1, -1, 1, -1 }, { calls[5].args[2], calls[6].args[2], calls[7].args[2], calls[8].args[2] }, "steps")
  t.assert_eq("diffview(history): Set as active commit", assert(find(history, "s")).desc)
  t.assert_eq(stl.fn.noop, assert(find(changes, "<Tab>")).callback, "Changes <Tab> skips the global jump")
  t.assert_eq(stl.fn.noop, assert(find(history, "<Tab>")).callback, "History <Tab> skips the global jump")
  t.assert_nil(find(keymap.gen_sbs(ctx, action, diffview.recorder()), "z;"), "side-by-side keeps the global z;")

  -- Side-by-side ]p and [p lead to the sidebar instead of putting into the previewed file.
  local sbs_action, sbs_calls = diffview.recorder()
  local sbs = keymap.gen_sbs(ctx, sbs_action, diffview.recorder())
  assert(find(sbs, "]p", "n")).callback()
  assert(find(sbs, "[p", "n")).callback()
  t.assert_eq("focus_preview_pane,focus_preview_pane", diffview.names(sbs_calls), "side-by-side ]p and [p")
end)

t:test("K and oi show file details in Changes and commit details in History, and J does nothing", function()
  local action, calls = diffview.recorder()
  local history_action, history_calls = diffview.recorder()
  local ctx = diffview.workspace_context({ layout = {}, history = {} })
  local changes, history = keymap.gen_changes(ctx, action), keymap.gen_history(ctx, action, history_action)
  for _, key in ipairs({ "K", "oi" }) do
    assert(find(changes, key)).callback()
    assert(find(history, key)).callback()
  end
  t.assert_eq("show_info,show_info", diffview.names(calls))
  t.assert_eq("show_details,show_details", diffview.names(history_calls))
  t.assert_eq(stl.fn.noop, assert(find(changes, "J")).callback, "Changes J skips the read-only join")
end)

t:test("Changes and History move with the tree keys, and History closes with q instead of oo", function()
  local action, calls = diffview.recorder()
  local history_action, history_calls = diffview.recorder()
  local ctx = diffview.workspace_context({ layout = {}, history = {} })
  local changes, history = keymap.gen_changes(ctx, action), keymap.gen_history(ctx, action, history_action)
  for _, key in ipairs({ "l", "h", "zh", "zl" }) do
    assert(find(changes, key)).callback()
    assert(find(history, key)).callback()
  end
  assert(find(history, "q")).callback()
  local moves = "expand_or_select,collapse_or_parent,collapse_or_parent,expand_recursive"
  t.assert_eq(moves .. ",close", diffview.names(calls))
  t.assert_eq(moves, diffview.names(history_calls))
  t.assert_eq(true, calls[3].args[2], "Changes zh collapses recursively")
  t.assert_eq(true, history_calls[3].args[2], "History zh collapses recursively")
  t.assert_nil(find(history, "oo"), "History oo")
  local sbs = keymap.gen_sbs(ctx, action, history_action)
  for _, key in ipairs({ "za", "zc", "zo", "gh", "gl" }) do
    t.assert_nil(find(changes, key), "Changes " .. key)
    t.assert_nil(find(history, key), "History " .. key)
    t.assert_nil(find(sbs, key), "side-by-side " .. key)
  end
end)

t:test("g? in every workspace pane shows the keymap help of the pane it is pressed in", function()
  local shown = {} ---@type era.view.keysheet.IBufferProps[]
  t:patch_table(require("era.view.keysheet"), "for_buffer", function(props)
    shown[#shown + 1] = props
    return { open = function() end }
  end)
  local action = require("era.m.diffview.view.workspace.action")
  local ctx = diffview.workspace_context({ layout = {}, history = {} })
  for _, keymaps in ipairs({
    keymap.gen_changes(ctx, action),
    keymap.gen_sbs(ctx, action, diffview.recorder()),
    keymap.gen_history(ctx, action, diffview.recorder()),
  }) do
    assert(find(keymaps, "g?")).callback()
  end
  t.assert_eq(3, #shown)
  for _, props in ipairs(shown) do
    t.assert_eq(vim.api.nvim_get_current_buf(), props.bufnr)
  end
end)

t:test("the refresh key refreshes the session from every workspace pane", function()
  local refreshes = 0
  local ctx = diffview.workspace_context({
    layout = {},
    history = {},
    refresh = function()
      refreshes = refreshes + 1
    end,
  })
  local action, history_action = diffview.recorder(), diffview.recorder()
  for _, keymaps in ipairs({
    keymap.gen_changes(ctx, action),
    keymap.gen_sbs(ctx, action, history_action),
    keymap.gen_history(ctx, action, history_action),
  }) do
    assert(find(keymaps, "<C-a>r")).callback()
  end
  t.assert_eq(3, refreshes)
end)

t:test("Changes keys route explorer-style tree navigation and copy filepath in both buffers", function()
  local action, calls = diffview.recorder()
  local changes = keymap.gen_changes(diffview.workspace_context({}), action)
  for _, key in ipairs({ "[i", "]i", "oc" }) do
    assert(find(changes, key)).callback()
  end
  t.assert_eq("goto_parent_node,goto_last_child_or_sibling,copy_filepath", diffview.names(calls))

  local ctx = changes_context()
  keymap.setup_changes(ctx, action)
  assert_installed(ctx, { "[i", "]i", "oc" })
end)

t:run()

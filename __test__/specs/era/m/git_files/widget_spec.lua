require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local support = require("__test__.specs.era.m.git_files._support.git_files")
local treeview = require("__test__.specs.ux.treeview._support.treeview")
local fs = require("__test__.support.fs")
local git = require("__test__.support.git")
local Paths = require("era.view.result_paths")
local metadata = support.metadata

---@return table
local function fixture()
  local root = support.changes(t, { ["dir/mixed.lua"] = { "one", "two", "three", "staged" } }, {
    ["dir/mixed.lua"] = { "one", "two", "three", "staged", "unstaged" },
    ["dir/second.lua"] = { "base", "second" },
  })
  local state = support.widget(t, root)
  state.widget._foldempty = false
  state.widget:toggle()
  support.ready(state.widget)
  return state
end

t:test("the widget fills the editor over the tabline and leaves the status line in sight", function()
  local state = fixture()
  local widget = state.widget
  local input = vim.api.nvim_win_get_config(widget.input:get_winnr())
  local unstaged = vim.api.nvim_win_get_config(widget.panes.unstaged.result:get_winnr())

  t.assert_eq(0, input.row, "top row, over the tabline")
  t.assert_eq(0, input.col, "left column")
  -- Borders flank the input on both sides and the lowest pane above and below.
  t.assert_eq(vim.o.columns, input.col + input.width + 2, "full width")
  t.assert_eq(vim.o.lines - vim.o.cmdheight - 1, unstaged.row + unstaged.height + 2, "status line row stays free")
  t.assert_eq(0, #state.warnings, vim.inspect(state.warnings))
end)

t:test("both trees have independent floating windows and retain roots and folds on reopening", function()
  local state = fixture()
  local widget = state.widget
  local staged, unstaged = widget.panes.staged, widget.panes.unstaged
  t.assert_true(staged.result:get_winnr() ~= unstaged.result:get_winnr())
  t.assert_eq("editor", vim.api.nvim_win_get_config(staged.result:get_winnr()).relative)
  t.assert_eq("editor", vim.api.nvim_win_get_config(unstaged.result:get_winnr()).relative)
  support.cursor(widget, "unstaged", "dir")
  widget:root("cursor")
  t.await(unstaged.result.draw())
  t.assert_eq(Paths.key(state.root .. "/dir"), unstaged.tree:root_key())
  t.assert_eq(Paths.key(state.root), staged.tree:root_key())
  staged.tree:collapse(Paths.key(state.root .. "/dir"), "collapse")
  t.await(staged.tree:ready())
  widget:hide()
  widget:toggle()
  support.ready(widget)
  t.assert_eq(Paths.key(state.root .. "/dir"), unstaged.tree:root_key())
  t.assert_true(staged.tree:retrieve(Paths.key(state.root .. "/dir")).collapsed)
  t.assert_eq(0, #state.warnings, vim.inspect(state.warnings))
end)

t:test("directory staging respects the active filter and leaves other unstaged files alone", function()
  local state = fixture()
  local widget = state.widget
  widget._query = "mixed"
  for _, pane in pairs(widget.panes) do
    t.await(pane.result.draw())
  end
  support.cursor(widget, "unstaged", "dir")
  t.await(assert(widget:transfer("unstaged")))
  support.ready(widget)
  t.assert_eq("dir/mixed.lua\n", git.run(state.root, { "diff", "--cached", "--name-only" }))
  t.assert_eq("dir/second.lua\n", git.run(state.root, { "diff", "--name-only" }))
  t.assert_true(git.run(state.root, { "show", ":dir/mixed.lua" }):find("unstaged", 1, true) ~= nil)
  t.assert_eq(0, #state.warnings, vim.inspect(state.warnings))
end)

for _, case in ipairs({
  { name = "marked files transfer together and source exhaustion moves focus to the other pane" },
  {
    name = "source exhaustion moves focus even when a Git refresh event supersedes the write's refresh",
    superseded = true,
  },
  { name = "in immersive mode source exhaustion shows the other pane in the column", immersive = true },
}) do
  t:test(case.name, function()
    local state = fixture()
    local widget, pane = state.widget, state.widget.panes.unstaged
    if case.superseded then
      -- The index refresh publishes a Git refresh event, whose refresh supersedes the one the write started.
      t:patch_table(era.m.git.state, "refresh_index", function()
        state.refreshed:next(state.refreshed:snapshot() + 1)
        return stl.c.Future.resolve()
      end)
    end
    for _, path in ipairs({ "dir/mixed.lua", "dir/second.lua" }) do
      pane.tree:toggle_select(Paths.key(state.root .. "/" .. path), true)
    end
    t.await(pane.tree:ready())
    widget:focus("unstaged")
    if case.immersive then widget:toggle_immersive() end
    t.await(assert(widget:transfer("unstaged")))
    support.ready(widget)
    t.assert_eq("", git.run(state.root, { "diff", "--name-only" }))
    t.assert_eq(0, pane.tree.totals.count, "the source pane is empty")
    t.assert_eq(2, widget.panes.staged.tree.totals.count)
    t.assert_true(widget.panes.staged.result:isfocused(), "focus moved to Staged")
    if case.immersive then
      local function hidden(scope)
        return vim.api.nvim_win_get_config(widget.panes[scope].result:get_winnr()).hide == true
      end
      t.assert_true(widget._immersive, "still immersive")
      t.assert_same({ false, true }, { hidden("staged"), hidden("unstaged") }, "the column shows Staged")
    end
    t.assert_eq(0, #state.warnings, vim.inspect(state.warnings))
  end)
end

t:test("a transfer Git refuses keeps the marks and the index state and is reported once", function()
  local state = fixture()
  local widget, pane = state.widget, state.widget.panes.unstaged
  local index_refreshes = 0
  t:patch_table(era.m.git.state, "refresh_index", function()
    index_refreshes = index_refreshes + 1
    return stl.c.Future.resolve()
  end)
  local keys = {} ---@type string[]
  for _, path in ipairs({ "dir/mixed.lua", "dir/second.lua" }) do
    keys[#keys + 1] = Paths.key(state.root .. "/" .. path)
    pane.tree:toggle_select(keys[#keys], true)
  end
  t.await(pane.tree:ready())
  widget:focus("unstaged")
  local index = git.run(state.root, { "ls-files", "--stage", "-z" })
  fs.write(state.root .. "/.git/index.lock", "")

  t.await(assert(widget:transfer("unstaged")))
  support.ready(widget)
  -- A further report would arrive within this window.
  vim.wait(200, function()
    return false
  end, 5)

  t.assert_eq(1, #state.warnings, vim.inspect(state.warnings))
  local message = state.warnings[1].message ---@type string
  local prefix = "Failed to stage `dir/mixed.lua` and 1 more: fatal: Unable to create '" ---@type string
  t.assert_true(vim.startswith(message, prefix), message)
  t.assert_eq(0, index_refreshes, "Git index state refreshes")
  local marked = pane.tree:selected_keys(false)
  table.sort(keys)
  table.sort(marked)
  t.assert_same(keys, marked, "marks")
  t.assert_eq(index, git.run(state.root, { "ls-files", "--stage", "-z" }), "the index")
end)

t:test("oi shows the details of the file at the cursor and reports a file absent from the worktree", function()
  local state = fixture()
  local widget = state.widget
  local shown ---@type string|nil
  t:patch_table(require("era.m.filetree.jobs"), "show_info", function(filepath)
    shown = filepath
    return stl.c.Future.resolve()
  end)
  local function info()
    for _, keymap in ipairs(require("era.m.git_files.keymaps").tree(widget)) do
      if keymap.key == "oi" then
        t.assert_same({ "K" }, keymap.aliases, "K shows the details as oi does")
        keymap.callback()
      end
    end
  end
  support.cursor(widget, "unstaged", "dir/second.lua")
  info()
  t.assert_eq(state.root .. "/dir/second.lua", shown)

  shown = nil
  widget:hide()
  vim.fn.delete(state.root .. "/outside.lua")
  widget:toggle()
  support.ready(widget)
  support.cursor(widget, "unstaged", "outside.lua")
  info()
  t.assert_nil(shown, "an absent file has no details")
  t.assert_eq(1, #state.warnings, vim.inspect(state.warnings))

  widget:hide()
  fs.symlink(t, state.root .. "/missing", state.root .. "/link.lua")
  widget:toggle()
  support.ready(widget)
  support.cursor(widget, "unstaged", "link.lua")
  info()
  t.assert_eq(state.root .. "/link.lua", shown, "a dangling symlink has details of its own")
end)

t:test("g? shows the keymap help of each pane", function()
  local state = fixture()
  local keymaps = require("era.m.git_files.keymaps")
  local shown = {} ---@type era.view.keysheet.IBufferProps[]
  t:patch_table(require("era.view.keysheet"), "for_buffer", function(props)
    shown[#shown + 1] = props
    return { open = function() end }
  end)
  for _, pane in ipairs({ keymaps.tree(state.widget), keymaps.preview(state.widget), keymaps.input(state.widget) }) do
    for _, keymap in ipairs(pane) do
      if keymap.key == "g?" then keymap.callback() end
    end
  end
  t.assert_eq(3, #shown, "tree, preview and input")
  t.assert_eq("Git Files", shown[1].title)
  t.assert_eq(vim.api.nvim_get_current_buf(), shown[1].bufnr)
end)

t:test("every pane refreshes with <C-a>r and its Cmd and Alt aliases, as the Picker does", function()
  local state = fixture()
  local keymaps = require("era.m.git_files.keymaps")
  local refreshes = {} ---@type boolean[]
  t:patch_table(state.widget, "refresh", function(_, force)
    refreshes[#refreshes + 1] = force
  end)
  for _, pane in ipairs({ keymaps.tree(state.widget), keymaps.input(state.widget), keymaps.preview(state.widget) }) do
    local refresh = nil ---@type stl.t.IKeymap|nil
    for _, keymap in ipairs(pane) do
      if keymap.key == "<C-a>r" then refresh = keymap end
    end
    local found = assert(refresh, "<C-a>r")
    t.assert_same({ "<D-r>", "<M-r>" }, found.aliases, "aliases")
    found.callback()
  end
  t.assert_same({ false, false, false }, refreshes, "tree, input and preview refresh as R does")
end)

t:test("the tree compacts directories with t3, the shared toggle key, and toggles the preview with tp", function()
  local state = fixture()
  local keymaps = {} ---@type table<string, stl.t.IKeymap>
  for _, keymap in ipairs(require("era.m.git_files.keymaps").tree(state.widget)) do
    keymaps[keymap.key] = keymap
  end
  t.assert_nil(keymaps.tf, "tf is gone")
  t.assert_eq("Git Files: toggle diff preview", keymaps.tp.desc)
  local compact = state.widget._foldempty
  keymaps.t3.callback()
  t.assert_eq(not compact, state.widget._foldempty)
end)

t:test("a Visual range stages all selected rows", function()
  local state = fixture()
  local widget = state.widget
  support.cursor(widget, "unstaged", "dir/mixed.lua")
  vim.cmd.normal({ args = { "Vj" }, bang = true })
  t:defer(function()
    vim.cmd.normal({ args = { vim.keycode("<Esc>") }, bang = true })
  end)
  t.await(assert(widget:transfer("unstaged")))
  support.ready(widget)
  t.assert_eq("", git.run(state.root, { "diff", "--name-only" }))
  t.assert_eq(2, widget.panes.staged.tree.totals.count)
  t.assert_eq(0, #state.warnings, vim.inspect(state.warnings))
end)

t:test("copy uses displayed paths for a Visual range and does not modify Git", function()
  local state = fixture()
  local widget = state.widget
  local copied
  t:patch_table(era.fn, "select_copy_filepaths", function(options)
    copied = options.filepaths
  end)
  local before = git.run(state.root, { "ls-files", "--stage", "-z" })
  support.cursor(widget, "unstaged", "dir/mixed.lua")
  vim.cmd.normal({ args = { "Vj" }, bang = true })
  t:defer(function()
    vim.cmd.normal({ args = { vim.keycode("<Esc>") }, bang = true })
  end)
  t.await(assert(widget:copy_paths()))
  t.assert_eq(2, #copied)
  t.assert_eq(state.root .. "/dir/mixed.lua", copied[1])
  t.assert_eq(state.root .. "/dir/second.lua", copied[2])
  t.assert_eq(before, git.run(state.root, { "ls-files", "--stage", "-z" }))
end)

t:test("oc in the inputbox copies the paths of the target tree", function()
  local state = fixture()
  local widget = state.widget
  local copied
  t:patch_table(era.fn, "select_copy_filepaths", function(options)
    copied = options.filepaths
  end)
  support.cursor(widget, "unstaged", "dir/second.lua")
  widget:focus("input")
  for _, keymap in ipairs(require("era.m.git_files.keymaps").input(widget)) do
    if keymap.key == "oc" then keymap.callback() end
  end
  t.wait_until(function()
    return copied ~= nil
  end, 5000, "copied paths")
  t.assert_same({ state.root .. "/dir/second.lua" }, copied)
end)

t:test("the inputbox takes the row keys of the trees and acts on the target tree", function()
  local state = fixture()
  local widget = state.widget
  local browsed = {} ---@type string[]
  t:patch_table(widget, "browse", function(_, action)
    browsed[#browsed + 1] = action .. " " .. widget._active
  end)
  local folded ---@type string|nil
  t:patch_table(widget.panes.staged.tree, "collapse", function(_, key, how, deep)
    folded = key .. " " .. how .. " " .. tostring(deep)
  end)
  local keymaps = {} ---@type table<string, stl.t.IKeymap>
  for _, keymap in ipairs(require("era.m.git_files.keymaps").input(widget)) do
    keymaps[keymap.key] = keymap
  end
  support.cursor(widget, "staged", "dir")
  widget:focus("input")
  for _, key in ipairs({ "oi", "oe", "of", "os", "oo", "<C-q>" }) do
    assert(keymaps[key], key).callback()
  end
  t.assert_same(
    { "info staged", "explorer staged", "find staged", "search staged", "system staged", "quickfix staged" },
    browsed
  )
  -- The tree keys the inputbox cannot type step and recurse on the expanded directory of the target tree.
  local dir = Paths.key(state.root .. "/dir")
  for _, case in ipairs({
    { "<C-l>", "expand nil" },
    { "<C-h>", "collapse false" },
    { "zl", "expand true" },
    { "zh", "collapse true" },
  }) do
    folded = nil
    assert(keymaps[case[1]], case[1]).callback()
    t.assert_eq(dir .. " " .. case[2], folded, case[1])
  end
  t.assert_same({ "K" }, keymaps.oi.aliases)

  -- With every staged row filtered out, the keys act on the unstaged tree, which becomes the most recently used one.
  widget._query = "second"
  for _, pane in pairs(widget.panes) do
    t.await(pane.result.draw())
  end
  browsed = {}
  keymaps.oi.callback()
  t.assert_same({ "info unstaged" }, browsed)
end)

t:test("open returns to the source window and a deleted file never opens an empty replacement", function()
  local state = fixture()
  local widget, opened = state.widget, {}
  t:patch_table(dot.win, "open_filepath", function(winnr, path)
    opened[#opened + 1] = { winnr, path }
  end)
  support.cursor(widget, "staged", "dir/mixed.lua")
  local origin = widget._origin
  widget:activate()
  t.assert_eq(1, #opened)
  t.assert_eq(origin, opened[1][1])
  t.assert_eq(state.root .. "/dir/mixed.lua", opened[1][2])
  t.assert_false(widget:isvisible())
  vim.fn.delete(state.root .. "/outside.lua")
  widget:toggle()
  support.ready(widget)
  support.cursor(widget, "unstaged", "outside.lua")
  widget:activate()
  t.assert_true(widget:isvisible())
  t.assert_eq(1, #opened)
  t.assert_eq(1, #state.warnings)
end)

t:test("native Git supplies different staged and unstaged counts for a partially staged file", function()
  local root = support.changes(t, { ["dir/mixed.lua"] = { "one", "two", "three", "staged one", "staged two" } }, {
    ["dir/mixed.lua"] = { "one", "two", "three", "staged one", "staged two", "unstaged" },
  })
  local state = support.widget(t, root)
  state.widget:toggle()
  support.ready(state.widget)
  local staged, unstaged = state.widget.panes.staged.tree, state.widget.panes.unstaged.tree
  t.assert_true(state.widget:isvisible())
  t.assert_eq(2, metadata(staged, root .. "/dir/mixed.lua").insertions)
  t.assert_eq(1, metadata(unstaged, root .. "/dir/mixed.lua").insertions)
  t.assert_eq(0, #state.warnings, vim.inspect(state.warnings))
end)

t:test("untracked, empty and binary files get honest stats without changing the real index", function()
  local root = support.repo(t)
  fs.write(root .. "/new.lua", { "one", "two", "three" })
  fs.write(root .. "/empty.txt", {})
  fs.write(root .. "/binary.dat", "a\0b\0c")
  local before = git.run(root, { "ls-files", "--stage", "-z" })
  local state = support.widget(t, root)
  state.widget:toggle()
  support.ready(state.widget)
  local tree = state.widget.panes.unstaged.tree
  local new = tree:retrieve(Paths.key(root .. "/new.lua")).git
  local empty = tree:retrieve(Paths.key(root .. "/empty.txt")).git
  local binary = tree:retrieve(Paths.key(root .. "/binary.dat")).git
  t.assert_eq(3, new.insertions)
  t.assert_eq(0, new.deletions)
  t.assert_eq(0, empty.insertions)
  t.assert_eq(1, binary.unknown)
  t.assert_nil(binary.insertions)
  t.assert_eq(before, git.run(root, { "ls-files", "--stage", "-z" }))
  t.assert_eq(0, #state.warnings, vim.inspect(state.warnings))
end)

-- Closing any one window of the widget closes all of them, and reopening shows both trees again.
for _, case in ipairs({
  { name = "closing either tree window closes the entire widget", window = "staged" },
  { name = "the single-line input survives reopening and closing it closes every pane", window = "input" },
}) do
  t:test(case.name, function()
    local state = fixture()
    local widget = state.widget
    if case.window == "input" then
      local bufnr = assert(widget.input:get_bufnr())
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "mixed", "path" })
      widget:hide()
      t.assert_eq("mixed path", widget._query, "closing commits the latest input before TextChanged")
      t.assert_eq(1, vim.api.nvim_buf_line_count(bufnr))
      widget:toggle()
      support.ready(widget)
      t.assert_eq("mixed path", vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1])
      t.assert_eq(1, vim.api.nvim_win_get_height(widget.input:get_winnr()))
      widget.input:set_content("mixed")
      for _, pane in pairs(widget.panes) do
        t.await(pane.result.draw())
      end
      t.assert_true(widget.panes.staged.tree:linecount() > 0)
      t.assert_true(widget.panes.unstaged.tree:linecount() > 0)
    end
    local window = case.window == "input" and widget.input or widget.panes[case.window].result
    vim.api.nvim_win_close(window:get_winnr(), true)
    t.assert_false(widget:isvisible())
    t.assert_false(widget.panes.staged.result:isvisible())
    t.assert_false(widget.panes.unstaged.result:isvisible())
    t.assert_false(widget.preview.surface:isvisible())
    widget:toggle()
    support.ready(widget)
    t.assert_true(widget.panes.staged.result:isvisible())
    t.assert_true(widget.panes.unstaged.result:isvisible())
  end)
end

t:test("opening keeps the input focused and targets Staged unless only Unstaged has visible rows", function()
  local state = fixture()
  local widget = state.widget
  t.assert_true(widget.input:isfocused())
  t.assert_eq("staged", widget._active)
  ---@param query                       string
  ---@return nil
  local function reopen(query)
    widget:hide()
    widget.input:set_content(query)
    widget:toggle()
    support.ready(widget)
  end
  reopen("second")
  t.assert_true(widget.panes.staged.tree.totals.count > 0)
  t.assert_eq(0, widget.panes.staged.tree:linecount(), "the retained query hides every staged file")
  t.assert_true(widget.input:isfocused())
  t.assert_eq("unstaged", widget._active)
  reopen("zznotfound")
  t.assert_eq("staged", widget._active, "Staged stays preferred when neither tree has visible rows")
  t.assert_eq(0, #state.warnings, vim.inspect(state.warnings))
end)

t:test("expansion keys typed ahead act on the tree their earlier keys produce", function()
  local state = fixture()
  local widget = state.widget
  local tree = widget.panes.unstaged.tree
  local dir = Paths.key(state.root .. "/dir")
  support.cursor(widget, "unstaged", "dir")
  local winnr = assert(widget.panes.unstaged.result:get_winnr())
  local row = vim.api.nvim_win_get_cursor(winnr)[1]
  ---@param keys                        string
  ---@return fun()
  local function feed(keys)
    -- Feeding with "x" runs every key before the event loop can publish the change of an earlier key.
    return function()
      vim.api.nvim_feedkeys(keys, "x", false)
    end
  end
  ---@param sequence                    string
  ---@return nil
  local function settled(sequence)
    support.ready(widget)
    t.assert_eq(row, vim.api.nvim_win_get_cursor(winnr)[1], sequence .. " keeps the cursor on dir")
  end
  treeview.assert_typed_ahead(t, tree, dir, feed("l"), feed("h"), settled)
  ---@param keys                        string
  ---@param expanded                    boolean
  ---@return nil
  local function step(keys, expanded)
    feed(keys)()
    t.wait_until(function()
      return not tree:collapse_pending() and tree:expanded(dir) == expanded
    end, 5000, string.format("%s must leave dir %s", keys, expanded and "expanded" or "collapsed"))
    settled(keys)
  end
  -- The sequences above leave dir collapsed; each key below changes it through its own mapping.
  step("zl", true)
  support.cursor(widget, "unstaged", "dir/mixed.lua")
  step("h", false)
  step("l", true)
  step("zh", false)
  t.assert_eq(0, #state.warnings, vim.inspect(state.warnings))
end)

t:run()

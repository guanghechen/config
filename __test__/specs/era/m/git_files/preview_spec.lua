require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local support = require("__test__.specs.era.m.git_files._support.git_files")
local fs = require("__test__.support.fs")
local git = require("__test__.support.git")

---@return table
local function fixture()
  -- Nvim 0.12 without a UI overruns the tabline buffers once 'columns' grows, corrupting the heap and
  -- crashing later; the preview needs the width but not the tabline.
  local showtabline, columns = vim.o.showtabline, vim.o.columns
  vim.o.showtabline = 0
  vim.o.columns = 150
  t:defer(function()
    vim.o.columns = columns
    vim.o.showtabline = showtabline
  end)
  local root = support.changes(t, { ["dir/mixed.lua"] = { "one", "two", "three", "only-staged" } }, {
    ["dir/mixed.lua"] = { "one", "two", "three", "only-staged", "only-unstaged" },
  })
  local state = support.widget(t, root)
  state.widget._preview_enabled = false
  state.widget:toggle()
  support.ready(state.widget)
  return state
end

---@param command                       string[]
---@return boolean
local function is_preview(command)
  return vim.tbl_contains(command, "--unified=3")
end

---@param preview                       era.m.git_files.Preview
---@param line                          string
---@return boolean
local function contains(preview, line)
  for _, row in ipairs(preview._rows) do
    if row.kind == "add" and row.text == line then return true end
  end
  return false
end

t:test("disabled preview launches no diff and enabled preview follows the selected side", function()
  local state = fixture()
  local widget, count = state.widget, 0
  local system = vim.system
  t:patch_table(vim, "system", function(command, options, callback)
    if is_preview(command) then count = count + 1 end
    return system(command, options, callback)
  end)
  support.cursor(widget, "unstaged", "dir/mixed.lua")
  vim.wait(180, function()
    return false
  end, 5)
  t.assert_eq(0, count)
  widget:toggle_preview()
  t.assert_true(widget.preview.surface:isvisible())
  t.wait_until(function()
    return contains(widget.preview, "only-unstaged")
  end, 5000)
  t.assert_false(contains(widget.preview, "only-staged"))
  support.cursor(widget, "staged", "dir/mixed.lua")
  t.wait_until(function()
    return contains(widget.preview, "only-staged")
  end, 5000)
  t.assert_false(contains(widget.preview, "only-unstaged"))
  t.assert_eq(2, count)
  widget:toggle_preview()
  support.cursor(widget, "unstaged", "dir/mixed.lua")
  vim.wait(180, function()
    return false
  end, 5)
  t.assert_eq(2, count)
end)

t:test("untracked diff accepts Git's exit status one and preserves the index", function()
  local state = fixture()
  fs.write(state.root .. "/new file.lua", { "untracked-line" })
  t.await(state.widget:refresh(false))
  support.ready(state.widget)
  local before = git.run(state.root, { "ls-files", "--stage", "-z" })
  support.cursor(state.widget, "unstaged", "new file.lua")
  state.widget:toggle_preview()
  t.wait_until(function()
    return contains(state.widget.preview, "untracked-line")
  end, 5000)
  t.assert_eq(before, git.run(state.root, { "ls-files", "--stage", "-z" }))
end)

t:test("hunk keys walk runs of changed lines like buffer hunk navigation and wrap at either end", function()
  local state = fixture()
  local widget, lines = state.widget, {}
  for index = 1, 30 do
    lines[index] = "line " .. index
  end
  fs.write(state.root .. "/long.lua", lines)
  git.run(state.root, { "add", "--", "long.lua" })
  git.run(state.root, { "commit", "-q", "-m", "long", "--", "long.lua" })
  lines[1], lines[5], lines[30] = "first", "fifth", "last"
  table.insert(lines, 21, "inserted")
  fs.write(state.root .. "/long.lua", lines)
  t.await(widget:refresh(false))
  support.cursor(widget, "unstaged", "long.lua")
  widget:toggle_preview()
  local preview = widget.preview.surface
  local headers, runs = {}, {} ---@type integer[], integer[]
  t.wait_until(function()
    headers, runs = {}, {}
    for lnum, line in ipairs(vim.api.nvim_buf_get_lines(assert(preview:get_bufnr()), 0, -1, false)) do
      if line:sub(1, 3) == "@@ " then
        headers[#headers + 1] = lnum
      elseif line == "line 1" or line == "line 5" or line == "inserted" or line == "line 30" then
        runs[#runs + 1] = lnum
      end
    end
    return #headers == 3 and #runs == 4
  end, 5000)
  t.assert_true(runs[2] < headers[2], "the first two runs share one @@ block")
  preview:focus()
  local winnr = assert(preview:get_winnr())
  vim.api.nvim_win_set_cursor(winnr, { headers[1], 0 })

  ---@param keys                        string
  ---@return integer
  local function press(keys)
    vim.cmd.normal(keys)
    return vim.api.nvim_win_get_cursor(winnr)[1]
  end
  t.assert_eq(runs[1], press("]j"), "from a header, next lands on the first changed line")
  t.assert_eq(runs[2], press("]h"), "next reaches a second run inside the same @@ block")
  t.assert_eq(runs[3], press("]H"))
  t.assert_eq(runs[4], press("]j"))
  t.assert_eq(runs[1], press("]j"), "next wraps to the first run")
  t.assert_eq(runs[4], press("[j"), "previous wraps to the last run")
  t.assert_eq(runs[3], press("[h"))
  vim.api.nvim_win_set_cursor(winnr, { runs[2] + 1, 0 })
  t.assert_eq(runs[1], press("[H"), "inside a run, previous skips its own start")
  vim.api.nvim_win_set_cursor(winnr, { runs[2] + 2, 0 })
  t.assert_eq(runs[2], press("[j"), "from context, previous lands on the run above")
  vim.api.nvim_win_set_cursor(winnr, { headers[1], 0 })
  t.assert_eq(runs[3], press("3]h"), "a count moves across that many runs")
  t.assert_eq(runs[1], press("2]j"), "a count wraps forward like repeated keys")
  t.assert_eq(runs[3], press("2[H"), "a count wraps backward like repeated keys")
end)

t:test("late preview output cannot replace a newer target or write after closing", function()
  local state = fixture()
  local widget, requests, killed = state.widget, {}, 0
  local system = vim.system
  t:patch_table(vim, "system", function(command, options, callback)
    if not is_preview(command) then return system(command, options, callback) end
    requests[#requests + 1] = { options = options, callback = callback }
    return {
      kill = function()
        killed = killed + 1
      end,
    }
  end)
  support.cursor(widget, "unstaged", "dir/mixed.lua")
  widget:toggle_preview()
  t.wait_until(function()
    return #requests == 1
  end, 5000)
  support.cursor(widget, "staged", "dir/mixed.lua")
  t.wait_until(function()
    return #requests == 2
  end, 5000)
  t.assert_eq(1, killed)
  requests[2].options.stdout(nil, "@@ -0,0 +1 @@\n+newer\n")
  requests[2].callback({ code = 0, signal = 0, stderr = "" })
  t.wait_until(function()
    return contains(widget.preview, "newer")
  end, 5000)
  requests[1].options.stdout(nil, "@@ -0,0 +1 @@\n+older\n")
  requests[1].callback({ code = 0, signal = 0, stderr = "" })
  vim.wait(20, function()
    return false
  end, 1)
  t.assert_true(contains(widget.preview, "newer"))
  support.cursor(widget, "unstaged", "dir/mixed.lua")
  t.wait_until(function()
    return #requests == 3
  end, 5000)
  widget:hide()
  local callback = assert(widget.preview._statuscolumn:match("dot%.G%.([%w_]+)"))
  widget:dispose()
  t.assert_nil(dot.G[callback], "disposing the preview releases its statuscolumn callback")
  requests[3].options.stdout(nil, "@@ -0,0 +1 @@\n+closed\n")
  requests[3].callback({ code = 0, signal = 0, stderr = "" })
  vim.wait(180, function()
    return false
  end, 5)
  t.assert_false(widget:isvisible())
  t.assert_false(contains(widget.preview, "closed"))
  t.assert_eq(2, killed)
end)

for _, case in ipairs({
  {
    name = "a diff whose Git a signal killed shows as unavailable rather than cut short",
    -- vim.system reports exit code 0 for a process a signal killed.
    result = { code = 0, signal = 9, stderr = "" },
    text = "Diff unavailable (signal 9)",
  },
  {
    name = "a diff that runs past its time limit shows that it timed out rather than its partial output",
    -- vim.system stops a process past its timeout with SIGTERM and reports exit code 124.
    result = { code = 124, signal = 15, stderr = "" },
    text = "Diff unavailable: timed out",
  },
}) do
  t:test(case.name, function()
    local state = fixture()
    local widget, requests = state.widget, {}
    local system = vim.system
    t:patch_table(vim, "system", function(command, options, callback)
      if not is_preview(command) then return system(command, options, callback) end
      requests[#requests + 1] = { options = options, callback = callback }
      return { kill = function() end }
    end)
    support.cursor(widget, "unstaged", "dir/mixed.lua")
    widget:toggle_preview()
    t.wait_until(function()
      return #requests == 1
    end, 5000)
    -- What Git wrote before it stopped can end with a whole hunk, which reads as a complete diff.
    requests[1].options.stdout(nil, "@@ -1 +1,2 @@\n one\n+partial\n")
    requests[1].callback(case.result)
    t.wait_until(function()
      local row = widget.preview._rows[1]
      return row ~= nil and row.kind == "info" and vim.startswith(row.text, "Diff unavailable")
    end, 5000, "unavailable diff")
    t.assert_same({ { kind = "info", text = case.text } }, widget.preview._rows, "the preview rows")
  end)
end

t:test("laying out while the preview is maximized keeps its frame and restores the joined border", function()
  local state = fixture()
  local widget = state.widget
  widget._preview_enabled = true
  widget:resize()
  local winnr = assert(widget.preview.surface:get_winnr())
  local joined = vim.api.nvim_win_get_config(winnr).border
  local Maximize = require("era.m.maximize")
  dot.state.status.winnr_command:next(winnr)
  t:defer(function()
    dot.state.maximized.clear_original_float()
  end)

  Maximize.toggle()
  widget:resize()
  local frame = vim.api.nvim_win_get_config(winnr).border
  t.assert_eq("╭", frame[1], "top-left corner while maximized")
  t.assert_eq("╰", frame[7], "bottom-left corner while maximized")
  Maximize.toggle()
  t.assert_same(joined, vim.api.nvim_win_get_config(winnr).border, "the border joined to the left panes")
end)

t:run()

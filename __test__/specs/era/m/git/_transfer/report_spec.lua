require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local diffview = require("__test__.specs.era.m.diffview._support.diffview")
local git_files = require("__test__.specs.era.m.git_files._support.git_files")
local fs = require("__test__.support.fs")
local action = require("era.m.diffview.view.workspace.action")

t:test("ghS, Git Files and Diffview each report a locked index once, with the same text", function()
  local root = diffview.committed(t, { ["f.txt"] = { "one" } })
  fs.write(root .. "/f.txt", { "two" })
  -- The Git Files widget records every report from here on, from whichever module.
  local state = git_files.widget(t, root)
  -- ghS stages an attached buffer; attaching would also start the watcher, which nothing here needs.
  t:patch_table(era.m.git.watcher, "update", function() end)
  vim.cmd.edit({ root .. "/f.txt", magic = { file = false } })
  local bufnr = vim.api.nvim_get_current_buf() ---@type integer
  t:defer(function()
    if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
  end)
  t.assert_true(era.m.git.buffer.attach(bufnr), "attaching")
  t.wait_until(function()
    return era.m.git.buffer.is_attached(bufnr)
  end, 5000, "attached")
  fs.write(root .. "/.git/index.lock", "")

  t.assert_false(t.await(era.m.git.hunk.stage_buffer()), "ghS staged")
  t.assert_eq(1, #state.warnings, "reports once ghS settles")
  state.widget:toggle()
  git_files.cursor(state.widget, "unstaged", "f.txt")
  t.await(assert(state.widget:transfer("unstaged")))
  t.assert_eq(2, #state.warnings, "reports once the Git Files gs settles")
  state.widget:hide()
  local session = diffview.open_workspace(t)
  diffview.cursor_on(session, "unstaged", "f.txt")
  action.stage(session)
  t.wait_until(function()
    return #state.warnings >= 3
  end, 10000, "the Diffview report")
  -- A further report would arrive within this window.
  vim.wait(200, function()
    return false
  end, 5)

  t.assert_eq(3, #state.warnings, vim.inspect(state.warnings))
  local message = state.warnings[1].message ---@type string
  t.assert_true(vim.startswith(message, "Failed to stage `f.txt`: fatal: Unable to create '"), message)
  t.assert_true(message:find("index.lock", 1, true) ~= nil, "Git's reason")
  t.assert_nil(message:find("traceback", 1, true), "no traceback")
  for i, report in ipairs(state.warnings) do
    t.assert_eq("stage", report.subject, "subject " .. i)
    t.assert_eq(message, report.message, "message " .. i)
  end
  t.assert_eq(0, #state.errors, vim.inspect(state.errors))
end)

t:run()

require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local fs = require("__test__.support.fs")
local git = require("__test__.support.git")

t:test("ghS settles with the buffer's hunks read from the index it wrote, without the watcher", function()
  local root = git.repo(t)
  fs.write(root .. "/f.txt", { "one", "two", "three" })
  git.commit(root, "base")
  fs.write(root .. "/f.txt", { "one", "TWO", "three" })
  t:patch_table(dot.path, "workspace", function()
    return root
  end)
  t:patch_table(dot.path, "is_git_repo", function()
    return true
  end)
  -- Attaching starts the watcher, whose index event would refresh the buffer as well.
  t:patch_table(era.m.git.watcher, "update", function() end)
  vim.cmd.edit({ root .. "/f.txt", magic = { file = false } })
  local bufnr = vim.api.nvim_get_current_buf() ---@type integer
  t:defer(function()
    if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
  end)
  t.assert_true(era.m.git.buffer.attach(bufnr), "attaching")
  t.wait_until(function()
    local cache = era.m.git.buffer.get_cache(bufnr)
    return cache ~= nil and cache.hunks ~= nil and #cache.hunks == 1
  end, 5000, "one unstaged hunk")

  t.assert_true(t.await(era.m.git.hunk.stage_buffer()), "staged")
  local cache = assert(era.m.git.buffer.get_cache(bufnr))
  t.assert_eq(0, #cache.hunks, "unstaged hunks once ghS settles")
  t.assert_eq(1, #cache.hunks_staged, "staged hunks once ghS settles")
end)

t:run()

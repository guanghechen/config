local bootstrap = require("__test__.support.bootstrap")
local fs = require("__test__.support.fs")
local harness = require("__test__.support.harness")

local t = harness.new()
bootstrap.with_native(t)

local Env = require("stl.env")

t:test("mkdirs makes a directory, or the one a file goes in, and takes an existing one as made", function()
  local root = t:tempdir()
  Env.mkdirs(vim.fs.joinpath(root, "a", "b"), true)
  t.assert_eq(1, vim.fn.isdirectory(vim.fs.joinpath(root, "a", "b")), "directory")
  Env.mkdirs(vim.fs.joinpath(root, "c", "d", "file.txt"), false)
  t.assert_eq(1, vim.fn.isdirectory(vim.fs.joinpath(root, "c", "d")), "directory of a file")
  t.assert_eq(0, vim.fn.filereadable(vim.fs.joinpath(root, "c", "d", "file.txt")), "no file")
  Env.mkdirs(vim.fs.joinpath(root, "a"), true)
end)

t:test("mkdirs takes a relative path from Neovim's directory", function()
  local root = t:tempdir()
  local cwd = vim.uv.cwd()
  vim.cmd.cd({ root, magic = { file = false } })
  t:defer(function()
    vim.cmd.cd({ cwd, magic = { file = false } })
  end)
  Env.mkdirs("relative/path", true)
  t.assert_eq(1, vim.fn.isdirectory(vim.fs.joinpath(root, "relative", "path")))
end)

t:test("mkdirs fails where a file stands in the way", function()
  local root = t:tempdir()
  vim.fn.writefile({ "x" }, vim.fs.joinpath(root, "file"))
  t.assert_false(pcall(Env.mkdirs, vim.fs.joinpath(root, "file", "sub"), true))
end)

t:test("locate_gitroot takes the toplevel Git reports when no .git lies above the directory", function()
  local root = t:tempdir()
  local worktree = vim.fs.joinpath(root, "worktree")
  local gitdir = vim.fs.joinpath(root, "repo.git")
  vim.fn.system({ "git", "init", "-q", worktree })
  t.assert_eq(0, vim.v.shell_error, "git init")
  assert(vim.uv.fs_rename(vim.fs.joinpath(worktree, ".git"), gitdir))
  local previous_dir, previous_work_tree = vim.env.GIT_DIR, vim.env.GIT_WORK_TREE
  vim.env.GIT_DIR, vim.env.GIT_WORK_TREE = gitdir, worktree
  t:defer(function()
    vim.env.GIT_DIR, vim.env.GIT_WORK_TREE = previous_dir, previous_work_tree
  end)
  t.assert_eq(fs.realpath(worktree), Env.locate_gitroot(worktree))
end)

t:test("locate_gitroot refuses the toplevel of a Git that a signal killed", function()
  if vim.fn.has("win32") == 1 then t.skip("a shell script stands in for Git") end
  local root = t:tempdir()
  local worktree, bin = vim.fs.joinpath(root, "worktree"), vim.fs.joinpath(root, "bin")
  vim.fn.mkdir(worktree, "p")
  vim.fn.mkdir(bin, "p")
  -- It prints an existing toplevel before it dies, as a Git cut short by a signal may have.
  local fake = vim.fs.joinpath(bin, "git")
  vim.fn.writefile({ "#!/bin/sh", "printf '%s\\n' '" .. worktree .. "'", "kill -9 $$" }, fake)
  t.assert_true(vim.uv.fs_chmod(fake, tonumber("755", 8)), "executable stand-in")
  local path = vim.env.PATH
  vim.env.PATH = bin .. ":" .. path
  t:defer(function()
    vim.env.PATH = path
  end)

  t.assert_nil(Env.locate_gitroot(worktree))
end)

t:run()

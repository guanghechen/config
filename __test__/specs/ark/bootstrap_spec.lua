local harness = require("__test__.support.harness")
local process = require("__test__.support.process")

local t = harness.new()

---@class ark.bootstrap.test.IOpts
---@field initial_cwd                   string
---@field filedir                      string
---@field gitroots                     table<string, string>
---@field rejected_dir                 string|nil

---@class ark.bootstrap.test.IRuntime
---@field cwd                           string
---@field cwd_updates                   string[]

---@param opts                          ark.bootstrap.test.IOpts
---@return ark.bootstrap.test.IRuntime
local function setup(opts)
  local runtime = {
    cwd = opts.initial_cwd,
    cwd_updates = {},
  } ---@type ark.bootstrap.test.IRuntime

  t:patch_global("stl", {
    env = {
      locate_gitroot = function(dirpath)
        return opts.gitroots[dirpath]
      end,
    },
  })
  t:patch_global("yoz", {
    path = {
      set_cwd = function(cwd)
        runtime.cwd_updates[#runtime.cwd_updates + 1] = cwd
      end,
    },
  })
  t:patch_table(vim.fn, "expand", function(expr)
    if expr == "%" then
      return opts.filedir .. "/file.lua"
    end
    if expr == "%:p:h" then
      return opts.filedir
    end
    error("unexpected expand expression: " .. expr)
  end)
  t:patch_table(vim.fn, "getcwd", function()
    return runtime.cwd
  end)
  t:patch_table(vim.uv, "cwd", function()
    return opts.initial_cwd
  end)
  t:patch_table(vim.api, "nvim_set_current_dir", function(dirpath)
    if dirpath == opts.rejected_dir then
      error("directory change failed")
    end
    runtime.cwd = dirpath
  end)
  t:patch_table(vim, "schedule", function() end)

  return runtime
end

local function setup_workspace()
  local bootstrap = assert(loadfile("lua/ark/bootstrap.lua"))()
  bootstrap.setup_workspace()
end

for _, case in ipairs({
  {
    name = "snapshots the selected ordinary directory",
    opts = { initial_cwd = "/shell", filedir = "/workspace/src", gitroots = {} },
    cwd = "/workspace/src",
  },
  {
    name = "snapshots the selected Git root",
    opts = { initial_cwd = "/shell", filedir = "/repo/src", gitroots = { ["/repo/src"] = "/repo" } },
    cwd = "/repo",
  },
  {
    name = "snapshots the existing CWD after a failed directory change",
    opts = { initial_cwd = "/shell", filedir = "/missing", gitroots = {}, rejected_dir = "/missing" },
    cwd = "/shell",
  },
}) do
  t:test(case.name, function()
    local runtime = setup(case.opts)

    setup_workspace()

    t.assert_eq(case.cwd, runtime.cwd, "effective CWD")
    t.assert_eq(1, #runtime.cwd_updates, "native CWD updates")
    t.assert_eq(runtime.cwd, runtime.cwd_updates[1], "native CWD")
  end)
end

t:test("the WSL vim.ui.open override returns no error for gx to report", function()
  t:patch_global("stl", { env = { IS_OSX = false, IS_NIX = false, IS_WSL = true, IS_WIN = false } })
  local started = {} ---@type string[][]
  t:patch_table(vim.fn, "jobstart", function(command)
    started[#started + 1] = command
    return 1
  end)
  -- `setup_shell` replaces it; the case puts the original back.
  t:patch_table(vim.ui, "open", vim.ui.open)
  assert(loadfile("lua/ark/bootstrap.lua"))().setup_shell()

  -- Neovim's `gx` notifies the second value it gets back as the error.
  local cmd, err = vim.ui.open("https://example.com")
  t.assert_nil(cmd, "no command object")
  t.assert_nil(err, "no error")
  t.assert_eq("fish", started[1][1], "opened through fish")
end)

---Sets the process environment variables in `values` until the case ends; `false` unsets one.
---@param values                        table<string, string|false>
---@return nil
local function with_env(values)
  for name, value in pairs(values) do
    local previous = vim.uv.os_getenv(name)
    if value then
      vim.uv.os_setenv(name, value)
    else
      vim.uv.os_unsetenv(name)
    end
    t:defer(function()
      if previous then
        vim.uv.os_setenv(name, previous)
      else
        vim.uv.os_unsetenv(name)
      end
    end)
  end
end

---The environment variables in `names` as a process started by this one inherits them.
---@param names                         string[]
---@return table<string, string>
local function child_env(names)
  local result = process.script(t, "__test__/specs/ark/_fixtures/bootstrap/env.lua", names)
  t.assert_eq(0, result.code, result.stderr)
  return vim.json.decode(result.stdout)
end

t:test("an editor Git starts for `git commit -a` keeps the commit's index from its own Git processes", function()
  with_env({
    GIT_EXEC_PATH = "/opt/git/libexec/git-core",
    GIT_INDEX_FILE = "/repo/.git/index.lock",
    GIT_DIR = "/repo/.git",
    GIT_CONFIG_PARAMETERS = "'core.autocrlf'='true'",
  })

  assert(loadfile("lua/ark/bootstrap.lua"))().setup_git_env()

  t.assert_same(
    { GIT_EXEC_PATH = "/opt/git/libexec/git-core" },
    child_env({ "GIT_EXEC_PATH", "GIT_INDEX_FILE", "GIT_DIR", "GIT_CONFIG_PARAMETERS" }),
    "inherited Git variables"
  )
end)

t:test("a Git repository chosen from the shell stays in the environment", function()
  with_env({ GIT_EXEC_PATH = false, GIT_DIR = "/home/dotfiles.git", GIT_WORK_TREE = "/home" })

  assert(loadfile("lua/ark/bootstrap.lua"))().setup_git_env()

  t.assert_same(
    { GIT_DIR = "/home/dotfiles.git", GIT_WORK_TREE = "/home" },
    child_env({ "GIT_DIR", "GIT_WORK_TREE" }),
    "inherited Git variables"
  )
end)

t:run()

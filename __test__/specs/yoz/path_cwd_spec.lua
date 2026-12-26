local harness = require("__test__.support.harness")
local native = require("yoz")

local t = harness.new()

local WINDOWS = vim.fn.has("win32") == 1 ---@type boolean

---@param input                         string
---@param label                         string
---@return nil
local function assert_synced(input, label)
  local dirpath = input .. "/" ---@type string
  local expected_canonical = native.canonical_path.from_os_path(dirpath, true) ---@type string
  local expected_canonical_without_trailing = native.canonical_path.from_os_path(dirpath, false) ---@type string

  -- The generic CWD is what relative() and is_descendant() resolve a relative path against.
  t.assert_eq("child", native.path.relative(input, "child", false, "/"), label .. " generic CWD")
  t.assert_true(native.path.is_descendant(input, "child"), label .. " generic CWD descendant")
  t.assert_eq(expected_canonical, native.canonical_path.get_cwd(), label .. " canonical CWD")
  t.assert_eq(
    expected_canonical_without_trailing,
    native.canonical_path.get_cwd_without_trailing(),
    label .. " canonical CWD without trailing separator"
  )
end

---Restores the native CWD, which the setter replaces, when the case ends.
---@return nil
local function defer_cwd_restore()
  local cwd = native.canonical_path.get_cwd() ---@type string
  t:defer(function()
    native.path.set_cwd(cwd)
  end)
end

t:test("path setter synchronizes both CWD representations", function()
  local input = WINDOWS and "C:\\workspace\\path-setter" or "/workspace/path-setter" ---@type string
  defer_cwd_restore()
  native.path.set_cwd(input)
  assert_synced(input, "path setter")
end)

t:test("root remains root without a trailing separator", function()
  defer_cwd_restore()
  native.path.set_cwd(WINDOWS and "\\" or "/")

  t.assert_eq("/", native.canonical_path.get_cwd(), "canonical root CWD")
  t.assert_eq("/", native.canonical_path.get_cwd_without_trailing(), "canonical root CWD without trailing separator")
end)

t:test("mkdirs takes a relative path from the process directory, not the CWD set before", function()
  local root, stale = t:tempdir(), t:tempdir()
  local cwd = vim.uv.cwd()
  defer_cwd_restore()
  native.path.set_cwd(stale)
  vim.cmd.cd({ root, magic = { file = false } })
  t:defer(function()
    vim.cmd.cd({ cwd, magic = { file = false } })
  end)

  native.path.mkdirs("relative/path")
  t.assert_eq(1, vim.fn.isdirectory(vim.fs.joinpath(root, "relative", "path")), "from the process directory")
  t.assert_eq(0, vim.fn.isdirectory(vim.fs.joinpath(stale, "relative")), "nothing from the CWD set before")
end)

t:run()

local t = require("__test__.support.harness").new()
local root = assert(vim.uv.cwd()) ---@type string

---Runs `init-debug-lsp.lua` in a child over a file list with nothing readable, so it writes an empty report to
---`output` and exits. The child starts outside any repository, with its state, data and cache in a temporary directory.
---@param output                        string
---@return vim.SystemCompleted
local function check(output)
  local home = t:tempdir()
  return vim
    .system({
      vim.v.progpath,
      "--headless",
      "-u",
      "NONE",
      "-i",
      "NONE",
      "-n",
      "--cmd",
      "set runtimepath^=" .. root,
      "-c",
      "lua FILE_PATHS = { '" .. home .. "/missing.lua' }",
      "-c",
      "lua OUTPUT_FILE = '" .. output .. "'",
      "-c",
      "luafile " .. root .. "/init-debug-lsp.lua",
    }, {
      cwd = home,
      env = { XDG_STATE_HOME = home .. "/state", XDG_DATA_HOME = home .. "/data", XDG_CACHE_HOME = home .. "/cache" },
      text = true,
      -- A check that keeps running after a failure times out here with code 124, within the suite's own limit.
      timeout = 10000,
    })
    :wait()
end

t:test("an LSP check that cannot write its report exits non-zero rather than keep running", function()
  local dir = t:tempdir()
  vim.fn.mkdir(dir .. "/folder", "p")
  vim.fn.writefile({}, dir .. "/file")

  local written = check(dir .. "/report/out.json")
  t.assert_eq(0, written.code, written.stderr)
  t.assert_true(vim.uv.fs_stat(dir .. "/report/out.json") ~= nil, "report written")
  -- One output names a folder, so it cannot be written; the other cannot have its folder created under a file.
  for _, output in ipairs({ dir .. "/folder", dir .. "/file/report/out.json" }) do
    local failed = check(output)
    t.assert_eq(1, failed.code, output .. ": " .. failed.stderr)
  end
end)

t:run()

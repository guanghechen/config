local harness = require("__test__.support.harness")
local native = require("yoz")

local t = harness.new()

t:test("from_os_path returns the slash form with dot segments collapsed", function()
  -- UNC and verbatim paths are left out: their leading \\ becomes one /, e.g. \\server\share\x -> /server/share/x.
  local cases = {
    { input = "/workspace/./src/../file.lua", expected = "/workspace/file.lua" },
    { input = [[C:\workspace\.\src\..\file.lua]], expected = "C:/workspace/file.lua" },
    { input = [[folder\literal.lua]], expected = "folder/literal.lua" },
  } ---@type { input: string, expected: string }[]

  for _, case in ipairs(cases) do
    for _, keep_trailing_slash in ipairs({ false, true }) do
      t.assert_eq(case.expected, native.canonical_path.from_os_path(case.input, keep_trailing_slash), case.input)
    end
  end
end)

t:test("from_os_path keeps a trailing separator only on request", function()
  local cases = {
    { input = "/workspace/src/", keep = "/workspace/src/", strip = "/workspace/src" },
    { input = [[C:\workspace\src\]], keep = "C:/workspace/src/", strip = "C:/workspace/src" },
  } ---@type { input: string, keep: string, strip: string }[]

  for _, case in ipairs(cases) do
    t.assert_eq(case.keep, native.canonical_path.from_os_path(case.input, true), case.input .. " keep")
    t.assert_eq(case.strip, native.canonical_path.from_os_path(case.input, false), case.input .. " strip")
  end
end)

t:test("to_os_path converts only canonical separators", function()
  local cases = {
    "/home/alice/work tree/项目/#notes",
    "C:/Users/alice/项目/#notes",
    "C:/",
    "folder/",
    "//server/share/folder/file",
  } ---@type string[]
  local sep = vim.fn.has("win32") == 1 and "\\" or "/" ---@type string

  for _, input in ipairs(cases) do
    local expected = input:gsub("/", sep) ---@type string
    t.assert_eq(expected, native.canonical_path.to_os_path(input), input)
  end

  local native_unc = [[\\server\share\file]]
  t.assert_eq(native_unc, native.canonical_path.to_os_path(native_unc), "native UNC no-op")
end)

t:run()

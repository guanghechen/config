local fs = require("__test__.support.fs")
local t = require("__test__.support.harness").new()

t:test("write creates directories and keeps bytes; read returns them", function()
  local path = vim.fs.joinpath(t:tempdir(), "a/b/data.bin")
  fs.write(path, "one\r\ntwo\0three")
  t.assert_eq("one\r\ntwo\0three", fs.read(path))
end)

t:test("lines end with a newline as writefile writes them, and no lines leave the file empty", function()
  local root = t:tempdir()
  fs.write(root .. "/lines", { "one", "two" })
  t.assert_eq("one\ntwo\n", fs.read(root .. "/lines"))
  fs.write(root .. "/empty", {})
  t.assert_eq("", fs.read(root .. "/empty"))
end)

t:test("symlink links a path to its target", function()
  local root = t:tempdir()
  fs.write(root .. "/target", "data")
  fs.symlink(t, "target", root .. "/link")
  t.assert_eq("link", assert(vim.uv.fs_lstat(root .. "/link")).type)
  t.assert_eq("data", fs.read(root .. "/link"))
end)

t:test("a symlink the system refuses to create ends the case as skipped", function()
  t:patch_table(vim.uv, "fs_symlink", function()
    return nil, "EPERM: operation not permitted: target -> link", "EPERM"
  end)
  local ok, err = pcall(fs.symlink, t, "target", "link")
  t.assert_false(ok)
  t.assert_eq("needs permission to create symbolic links", type(err) == "table" and err.reason or err)
end)

t:test("other symlink failures fail the case", function()
  t:patch_table(vim.uv, "fs_symlink", function()
    return nil, "EEXIST: file already exists: target -> link", "EEXIST"
  end)
  t.assert_error(function()
    fs.symlink(t, "target", "link")
  end, "EEXIST: file already exists: target -> link")
end)

t:run()

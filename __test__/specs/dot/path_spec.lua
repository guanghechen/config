require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()

---Treats a top directory as existing when its spelling matches one of `tops`, whatever its separators and case.
---@param tops                          string[]
---@return nil
local function with_tops(tops)
  t:patch_table(yoz.path, "is_exist_directory", function(path)
    return vim.tbl_contains(tops, (path:gsub("\\", "/"):lower()))
  end)
end

t:test("typed_path names a path under an existing top directory or home, and leaves other terms", function()
  t:patch_table(stl.env, "IS_WIN", false)
  t:patch_table(vim.uv, "os_homedir", function()
    return "/home/x"
  end)
  with_tops({ "/usr" })
  t.assert_eq("/usr/lib", dot.path.typed_path("/usr/lib"))
  t.assert_eq("/usr/a\\b", dot.path.typed_path("/usr/a\\b"), "a backslash stays a name character")
  t.assert_eq("/home/x/proj", dot.path.typed_path("~/proj"))
  t.assert_nil(dot.path.typed_path("/init.lua"), "a top that does not exist")
  t.assert_nil(dot.path.typed_path("lua/a.lua"), "a relative term")
  t.assert_nil(dot.path.typed_path("C:\\usr\\lib"), "a drive path off Windows")
end)

t:test("typed_path on Windows names drive paths and home in the C:/ form roots take", function()
  t:patch_table(stl.env, "IS_WIN", true)
  t:patch_table(vim.uv, "os_homedir", function()
    return "c:\\Users\\x"
  end)
  with_tops({ "c:/users" })
  t.assert_eq("C:/Users/x/proj/a.lua", dot.path.typed_path("c:\\Users\\x\\proj\\a.lua"), "a lower-case drive")
  t.assert_eq("C:/Users/x/proj/", dot.path.typed_path("C:/Users/x/proj/"), "a trailing separator stays")
  t.assert_eq("C:/Users/x/proj", dot.path.typed_path("~/proj"), "home")
  t.assert_nil(dot.path.typed_path("C:\\"), "a drive root names no top directory")
  t.assert_nil(dot.path.typed_path("C:Users"), "a drive-relative path")
  t.assert_nil(dot.path.typed_path("D:\\missing\\a"), "a top that does not exist")
end)

t:run()

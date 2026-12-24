require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local file = require("era.m.nvimbar.component.file")

t:test("the file size refreshes when a write changes the buffer's changedtick", function()
  local size = file.size("f_sl")
  local shown = { filepath = "/project/main.lua", changedtick = 4 }
  t.assert_false(size.will_change(shown, shown), "nothing happened")
  t.assert_true(size.will_change({ filepath = "/project/main.lua", changedtick = 5 }, shown), "written")
end)

t:run()

require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local Setting = require("era.view.setting")

for _, case in ipairs({
  {
    name = "open puts the cursor where the caller asks",
    cursor = { text_cursor_row = 1, text_cursor_col = 1 },
    row = 1,
  },
  { name = "open puts the cursor on the last line by default", cursor = {}, row = 3 },
}) do
  t:test(case.name, function()
    local setting = Setting.new({
      position = "center",
      on_confirm = function()
        return true
      end,
    })
    t:defer(function()
      setting:close()
    end)
    setting:open(vim.tbl_extend("force", { initial_value = { key = "value" } }, case.cursor))
    t.assert_eq(case.row, vim.api.nvim_win_get_cursor(assert(setting:get_winnr()))[1], "cursor row")
  end)
end

t:run()

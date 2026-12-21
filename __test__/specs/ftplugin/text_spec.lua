require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()

t:test("a log file opens as text, where K previews the JSON on a line or in a selection", function()
  t.assert_eq("text", vim.filetype.match({ filename = "app.log" }), "log filetype")
  local bufnr = t:buffer(nil, { current = true })
  vim.api.nvim_buf_call(bufnr, function()
    dofile("ftplugin/text.lua")
  end)
  t.assert_eq("log: Preview JSON from current line", vim.fn.maparg("K", "n", false, true).desc, "normal mode")
  t.assert_eq("log: Preview JSON from selection", vim.fn.maparg("K", "x", false, true).desc, "visual mode")
end)

t:run()

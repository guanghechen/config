local harness = require("__test__.support.harness")
require("ark.bootstrap").setup()

local t = harness.new()

t:test("the theme picker colors each swatch from the scheme's unified palette", function()
  local opts = nil ---@type table|nil
  t:patch_table(vim.ui, "select", function(_, value)
    opts = value
  end)
  t:patch_table(package.loaded, "era.m.toggle.theme", nil)
  require("era.m.toggle.theme").theme(nil)

  local name = "vsc-light-modern" ---@type string
  local presentation = assert(opts, "picker options").present(nil, { text = name })
  local unified = dot.theme.scheme[name].palette.unified
  t.assert_eq(30, #presentation.highlights, "swatches")
  for _, highlight in ipairs(presentation.highlights) do
    local color = assert(highlight.hlname:match("__(%w+)$"), highlight.hlname)
    local bg = vim.api.nvim_get_hl(0, { name = highlight.hlname, link = false }).bg
    t.assert_eq(tonumber(unified[color]:sub(2), 16), bg, color)
  end
end)

t:run()

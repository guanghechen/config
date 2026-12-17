local bootstrap = require("__test__.support.bootstrap")
local harness = require("__test__.support.harness")
local t = harness.new()

bootstrap.with_global(t, "era", {
  m = {
    lsp = {
      event = {
        get_capabilities = vim.lsp.protocol.make_client_capabilities,
        on_attach = function() end,
      },
    },
  },
})

local config = dofile("lsp/clangd.lua")

t:test("switching source and header opens the literal header path", function()
  local root = t:tempdir()
  local header = root .. "/folder#78/100% done.h"
  vim.fn.mkdir(vim.fs.dirname(header), "p")
  vim.fn.writefile({}, header)
  local bufnr = t:buffer(nil, { name = root .. "/folder#78/100% done.c", current = true })
  config.on_attach({
    supports_method = function()
      return true
    end,
    request = function(_, _, _, handler)
      handler(nil, vim.uri.from_fname(header))
    end,
  }, bufnr)

  vim.cmd.LspClangdSwitchSourceHeader()
  local opened = vim.api.nvim_get_current_buf()
  t:defer(function()
    vim.api.nvim_buf_delete(opened, { force = true })
  end)
  t.assert_eq(vim.uv.fs_realpath(header), vim.api.nvim_buf_get_name(opened), "literal header path")
end)

t:run()

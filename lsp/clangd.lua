local __module_name__ = "lsp.clangd" ---@type string

-- https://github.com/neovim/nvim-lspconfig/blob/cfc12beefe39cdcb77ff81fa49e71cc42cdf4fbc/lsp/clangd.lua
-- Derived from nvim-lspconfig (Apache-2.0); license in licenses/nvim-lspconfig.txt.
-- https://github.com/neovim/nvim-lspconfig/blob/master/doc/configs.md#clangd

---@class lsp.clangd.InitializeResult: lsp.InitializeResult
---@field offsetEncoding? string

-- https://clangd.llvm.org/extensions.html#switch-between-sourceheader
---@param bufnr                         integer
---@param client                        ?vim.lsp.Client
---@return nil
local function switch_source_header(bufnr, client)
  local method_name = "textDocument/switchSourceHeader"
  ---@diagnostic disable-next-line:param-type-mismatch
  if not client or not client:supports_method(method_name) then
    stl.reporter.warn({
      from = __module_name__,
      subject = "switch_source_header",
      message = string.format("method %s is not supported by any servers active on the current buffer", method_name),
    })
    return
  end
  local params = vim.lsp.util.make_text_document_params(bufnr)
  ---@diagnostic disable-next-line:param-type-mismatch
  client:request(method_name, params, function(err, result)
    if err then
      error(tostring(err))
    end
    if not result then
      stl.reporter.info({
        from = __module_name__,
        subject = "switch_source_header",
        message = "corresponding file cannot be determined",
      })
      return
    end
    vim.cmd.edit({ vim.uri.to_fname(result), magic = { file = false } })
  end, bufnr)
end

---@param bufnr                         integer
---@param client                        ?vim.lsp.Client
---@return nil
local function symbol_info(bufnr, client)
  local method_name = "textDocument/symbolInfo"
  ---@diagnostic disable-next-line:param-type-mismatch
  if not client or not client:supports_method(method_name) then
    stl.reporter.error({
      from = __module_name__,
      subject = "symbol_info",
      message = "Clangd client not found",
    })
    return
  end
  local winnr = vim.api.nvim_get_current_win() ---@type integer
  local params = vim.lsp.util.make_position_params(winnr, client.offset_encoding)
  ---@diagnostic disable-next-line:param-type-mismatch
  client:request(method_name, params, function(err, res)
    if err or #res == 0 then
      -- Clangd always returns an error, there is no reason to parse it
      return
    end
    local container = string.format("container: %s", res[1].containerName) ---@type string
    local name = string.format("name: %s", res[1].name) ---@type string
    vim.lsp.util.open_floating_preview({ name, container }, "", {
      height = 2,
      width = math.max(string.len(name), string.len(container)),
      focusable = false,
      focus = false,
      title = "Symbol Info",
    })
  end, bufnr)
end

---@param client                        vim.lsp.Client
---@param bufnr                         integer
local function on_attach(client, bufnr)
  era.m.lsp.event.on_attach(client, bufnr)

  vim.api.nvim_buf_create_user_command(bufnr, "LspClangdSwitchSourceHeader", function()
    switch_source_header(bufnr, client)
  end, { desc = "Switch between source/header" })

  vim.api.nvim_buf_create_user_command(bufnr, "LspClangdShowSymbolInfo", function()
    symbol_info(bufnr, client)
  end, { desc = "Show symbol info" })
end

---@param client                        vim.lsp.Client
---@param init_result                   lsp.clangd.InitializeResult
local function on_init(client, init_result)
  if init_result.offsetEncoding then
    client.offset_encoding = init_result.offsetEncoding
  end
end

local capabilities = era.m.lsp.event.get_capabilities()
local text_document = capabilities.textDocument --[[@as lsp.TextDocumentClientCapabilities]]
local completion = text_document.completion --[[@as lsp.CompletionClientCapabilities]]
---@diagnostic disable-next-line: inject-field
completion.editsNearCursor = true
---@diagnostic disable-next-line: inject-field
capabilities.offsetEncoding = { "utf-8", "utf-16" }

---@type vim.lsp.Config
return {
  capabilities = capabilities,
  cmd = {
    "clangd",
    "--background-index",
    "--clang-tidy",
    "--header-insertion=iwyu",
    "--completion-style=detailed",
    "--function-arg-placeholders",
    "--fallback-style=llvm",
  },
  filetypes = { "c", "c.doxygen", "cpp", "cpp.doxygen", "objc", "objcpp", "cuda" },
  init_options = {
    usePlaceholders = true,
    completeUnimported = true,
    clangdFileStatus = true,
  },
  root_markers = {
    ".clangd",
    ".clang-tidy",
    ".clang-format",
    "compile_commands.json",
    "compile_flags.txt",
    "configure.ac", -- AutoTools
    ".git",
  },
  get_language_id = function(_, ftype)
    local language_ids = { objc = "objective-c", objcpp = "objective-cpp", cuda = "cuda-cpp" }
    return language_ids[ftype] or ftype
  end,
  on_attach = on_attach,
  on_init = on_init,
}

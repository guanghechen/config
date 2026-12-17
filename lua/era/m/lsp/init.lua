---@see https://github.com/neovim/nvim-lspconfig

---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.m.lsp" ---@type string

---@class era.m.lsp.__mods
local __mods = {
  action = "era.m.lsp.action",
  diagnostic = "era.m.lsp.diagnostic",
  event = "era.m.lsp.event",
  fn = "era.m.lsp.fn",
  illuminate = "era.m.lsp.illuminate",
  reference = "era.m.lsp.reference",
  symbols = "era.m.lsp.symbols",
}

---@class era.m.lsp
---@field public __mods                 era.m.lsp.__mods
---@field public action                 era.m.lsp.action
---@field public diagnostic             era.m.lsp.diagnostic
---@field public event                  era.m.lsp.event
---@field public fn                     era.m.lsp.fn
---@field public illuminate             era.m.lsp.illuminate
---@field public reference              era.m.lsp.reference
---@field public symbols                era.m.lsp.symbols
local M = setmetatable({
  __mods = __mods,
}, {
  __index = function(t, k)
    local m = __mods[k] ---@type string|nil
    if m == nil then
      return rawget(t, k)
    end
    return require(m)
  end,
})

----------------------------------------------------------------------------------------------------

---@type table<string, string[]>
local ft_to_lsp_map = {
  astro = { "eslint", "biome", "emmet_language_server" },
  bash = { "bashls" },
  c = { "clangd" },
  ["c.doxygen"] = { "clangd" },
  cpp = { "clangd" },
  ["cpp.doxygen"] = { "clangd" },
  cs = { "roslyn_ls" },
  css = { "cssls", "biome", "tailwindcss", "emmet_language_server" },
  cuda = { "clangd" },
  dart = { "dartls" },
  dockerfile = { "dockerls" },
  eruby = { "emmet_language_server" },
  excalidraw = { "jsonls" },
  graphql = { "biome" },
  handlebars = { "tailwindcss" },
  hbs = { "tailwindcss" },
  html = { "html", "biome", "tailwindcss", "emmet_language_server" },
  htmlangular = { "eslint", "emmet_language_server" },
  htmldjango = { "emmet_language_server" },
  javascript = { "vtsls", "tsc", "denols", "eslint", "biome", "tailwindcss" },
  javascriptreact = { "vtsls", "tsc", "denols", "eslint", "biome", "tailwindcss", "emmet_language_server" },
  json = { "jsonls", "biome" },
  jsonc = { "jsonls", "biome" },
  less = { "cssls", "tailwindcss", "emmet_language_server" },
  lua = { "lua_ls" },
  mdx = { "tailwindcss" },
  objc = { "clangd" },
  objcpp = { "clangd" },
  postcss = { "tailwindcss" },
  python = { "basedpyright", "ruff" },
  rust = { "rust_analyzer" },
  sass = { "tailwindcss", "emmet_language_server" },
  scss = { "cssls", "tailwindcss", "emmet_language_server" },
  sh = { "bashls" },
  stylus = { "tailwindcss" },
  svelte = { "eslint", "biome", "tailwindcss", "emmet_language_server" },
  templ = { "html", "tailwindcss" },
  toml = { "taplo" },
  typescript = { "vtsls", "tsc", "denols", "eslint", "biome", "tailwindcss" },
  typescriptreact = { "vtsls", "tsc", "denols", "eslint", "biome", "tailwindcss", "emmet_language_server" },
  vue = { "biome" },
  yaml = { "yamlls" },
  ["yaml.docker-compose"] = { "yamlls", "docker_compose_language_service" },
  ["yaml.gitlab"] = { "yamlls" },
  ["yaml.helm-values"] = { "yamlls" },
}

---@type table<string, true>
local enabled_lsp_set = {}

---@param ft                            string
---@return nil
local function enable_lsp_for_filetype(ft)
  local lsp_servers = ft_to_lsp_map[ft]
  if lsp_servers == nil then
    return
  end

  local lsp_servers_to_enable = {} ---@type string[]
  for _, lsp in ipairs(lsp_servers) do
    if not enabled_lsp_set[lsp] then
      lsp_servers_to_enable[#lsp_servers_to_enable + 1] = lsp
    end
  end

  if #lsp_servers_to_enable < 1 then
    return
  end

  vim.lsp.enable(lsp_servers_to_enable)

  -- Commit only after the entire batch succeeds, so failures remain retryable.
  for _, lsp in ipairs(lsp_servers_to_enable) do
    enabled_lsp_set[lsp] = true
  end
end

----------------------------------------------------------------------------------------------------

---@return nil
function M.dressing()
  M.event.dressing()
  M.diagnostic.setup()
  vim.lsp.buf.code_action = M.action.code_action

  vim.api.nvim_create_autocmd("FileType", {
    group = stl.nvim.fn.augroup(__module_name__ .. ".dressing"),
    callback = function(args)
      enable_lsp_for_filetype(args.match)
    end,
  })

  -- Dressing is deferred, so FileType may already have fired for loaded buffers.
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
      local ft = vim.api.nvim_get_option_value("filetype", { buf = bufnr }) ---@type string
      if ft ~= "" then
        enable_lsp_for_filetype(ft)
      end
    end
  end
end

return M

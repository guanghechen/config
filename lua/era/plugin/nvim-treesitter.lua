---@see https://github.com/nvim-treesitter/nvim-treesitter

local __module_name__ = "era.plugin.nvim-treesitter" ---@type string

----------------------------------------------------------------------------------------------------

-- Filetypes, not file extensions: the FileType pattern and buffer checks compare 'filetype'.
---@type string[]
local ensure_filetypes = {
  "bash",
  "c",
  "cpp",
  "cs",
  "css",
  "dart",
  "diff",
  "dockerfile",
  "fish",
  "gitcommit",
  "gitconfig",
  "gitignore",
  "gitrebase",
  "glsl",
  "go",
  "gomod",
  "gosum",
  "html",
  "javascript",
  "javascriptreact",
  "json",
  "json5",
  "jsonc",
  "less",
  "lua",
  "make",
  "markdown",
  "ninja",
  "notepad",
  "python",
  "query",
  "rst",
  "rust",
  "scss",
  "sh",
  "sql",
  "tex",
  "toml",
  "typescript",
  "typescriptreact",
  "vim",
  "xml",
  "yaml",
  "zsh",
}

---@type string[]
local ensure_installed = {
  "bash",
  "c",
  "c_sharp",
  "cpp",
  "css",
  "dart",
  "diff",
  "dockerfile",
  "fish",
  "git_config",
  "git_rebase",
  "gitcommit",
  "gitignore",
  "gitattributes",
  "glsl",
  "go",
  "gomod",
  "html",
  "javascript",
  "jsdoc",
  "json",
  "json5",
  "latex",
  "lua",
  "luap",
  "make",
  "markdown",
  "markdown_inline",
  "ninja",
  "rst",
  "python",
  "query",
  "regex",
  "rust",
  "sql",
  "toml",
  "tsx",
  "typescript",
  "vim",
  "vimdoc",
  "xml",
  "yaml",
}

---@param subject                       string
---@param callback                      fun(): nil
---@return nil
local function install(subject, callback)
  if vim.fn.executable("tree-sitter") == 1 then
    callback()
    return
  end

  if not pcall(require, "mason") then
    stl.reporter.error({
      from = __module_name__,
      subject = subject,
      message = "The `tree-sitter` executable is missing, and `mason.nvim` is not available to install it.",
    })
    return
  end

  -- check again since we might have installed it already
  if vim.fn.executable("tree-sitter") == 1 then
    callback()
    return
  end

  local mr = require("mason-registry")
  mr.refresh(function()
    local p = mr.get_package("tree-sitter-cli")
    if not p:is_installed() then
      stl.reporter.info({
        from = __module_name__,
        subject = subject,
        message = "Installing `tree-sitter-cli` with `mason.nvim`...",
      })

      p:install(
        nil,
        vim.schedule_wrap(function(success)
          if success then
            stl.reporter.info({
              from = __module_name__,
              subject = subject,
              message = "Installed `tree-sitter-cli` with `mason.nvim`.",
            })
            callback()
          else
            stl.reporter.error({
              from = __module_name__,
              subject = subject,
              message = "**treesitter-main** requires the `tree-sitter` executable to be installed",
            })
          end
        end)
      )
    end
  end)
end

---@param node                          TSNode
---@return TSNode|nil
local function find_conditional_node(node)
  local node_type = node:type() ---@type string
  if node_type == "ternary_expression" or node_type == "if_statement" then
    return node
  end

  local parent = node:parent()
  return parent and find_conditional_node(parent)
end

---@return nil
local function action_swap_conditional_branches()
  local tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  local bufnr_sourcefile = dot.tab.retrieve_bufnr_sourcefile(tabnr) ---@type integer|nil
  if bufnr_sourcefile == nil then
    return
  end

  local filetype = vim.api.nvim_get_option_value("filetype", { buf = bufnr_sourcefile })
  local lang = vim.treesitter.language.get_lang(filetype)
  if not lang or not pcall(vim.treesitter.language.inspect, lang) then
    stl.reporter.error({
      from = __module_name__,
      subject = "swap conditional branches",
      message = "No treesitter parser for current language",
    })
    return
  end

  local node = vim.treesitter.get_node({ bufnr = bufnr_sourcefile })
  local conditional_node = node and find_conditional_node(node)
  if not conditional_node then
    return
  end

  local consequence = conditional_node:field("consequence")[1]
  local alternate = conditional_node:field("alternative")[1]
  if consequence == nil or alternate == nil then
    return
  end

  if consequence:type() == "statement_block" then
    consequence = consequence:child(1) or consequence
  end
  if alternate:type() == "else_clause" or alternate:type() == "else_statement" then
    alternate = alternate:child(1) or alternate
  end
  if alternate:type() == "statement_block" then
    alternate = alternate:child(1) or alternate
  end

  local csr, csc, cer, cec = consequence:range() ---@type integer, integer, integer, integer
  local asr, asc, aer, aec = alternate:range() ---@type integer, integer, integer, integer

  ---@type string
  local consequence_text = table.concat(vim.api.nvim_buf_get_text(bufnr_sourcefile, csr, csc, cer, cec, {}), "\n")

  ---@type string
  local alternate_text = table.concat(vim.api.nvim_buf_get_text(bufnr_sourcefile, asr, asc, aer, aec, {}), "\n")

  ---@type string
  local middle_text = table.concat(vim.api.nvim_buf_get_text(bufnr_sourcefile, cer, cec, asr, asc, {}), "\n")

  local text = alternate_text .. middle_text .. consequence_text ---@type string
  local lines = vim.split(text, "\n", { plain = true }) ---@type string[]
  vim.api.nvim_buf_set_text(bufnr_sourcefile, csr, csc, aer, aec, lines)
end

----------------------------------------------------------------------------------------------------

---@class era.plugin.nvim_treesitter
---@field public swap_conditional_branches fun(): nil
local M = {
  swap_conditional_branches = action_swap_conditional_branches,
}

----------------------------------------------------------------------------------------------------

local install_dir = dot.path.locate_data_filepath("treesitter") ---@type string

-- The installed parsers are on the runtimepath from startup, not only once the plugin loads on VeryLazy: the markdown
-- and lua ftplugins already parse a file given on the command line, and Neovim memoizes per language whether an
-- injection finds a parser (`has_parser` in vim/treesitter/languagetree.lua), so a miss lasts until a garbage
-- collection happens to drop it.
vim.opt.runtimepath:prepend(install_dir)
-- Scrolling a Lua file with luadoc injections takes 7-10 ms at p95 against 3 without them, typing 9-10 against 6.
vim.treesitter.query.set(
  "lua",
  "injections",
  table.concat(vim.fn.readfile(dot.path.locate_config_filepath("queries/lua/injections.scm")), "\n")
)

---@type era.m.plugin.IPluginSpec
M.spec = {
  name = "nvim-treesitter",
  event = "VeryLazy",
  cmd = { "TSUpdate", "TSInstall", "TSLog", "TSUninstall" },
  build = function()
    install("build", function()
      local treesitter = require("nvim-treesitter")
      treesitter.update(nil, { summary = true })
    end)
  end,
  opts = {
    folds = { enable = true },
    highlight = { enable = true },
    indent = { enable = true },
    install_dir = install_dir,
  },
  config = function(_, opts)
    -- `setup` puts `install_dir` on the runtimepath once more.
    vim.opt.runtimepath:remove(opts.install_dir)
    require("nvim-treesitter").setup(opts)
    vim.api.nvim_create_user_command("TreesitterInstallAll", function()
      install("setup", function()
        require("nvim-treesitter").install(ensure_installed, { summary = true })
      end)
    end, {})

    vim.treesitter.language.register("c_sharp", "cs")
    vim.treesitter.language.register("json", "excalidraw")
    vim.treesitter.language.register("json", "jsonc")

    local augroup = stl.nvim.fn.augroup(__module_name__) ---@type integer
    local ensured_filetype_set = {} ---@type table<string, true>
    for _, filetype in ipairs(ensure_filetypes) do
      ensured_filetype_set[filetype] = true
    end

    ---@param bufnr                      integer
    ---@return string|nil
    local function resolve_lang(bufnr)
      if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
        return
      end

      local filetype = vim.api.nvim_get_option_value("filetype", { buf = bufnr }) ---@type string
      if not ensured_filetype_set[filetype] then
        return
      end
      return vim.treesitter.language.get_lang(filetype)
    end

    ---@param bufnr                      integer
    ---@return string|nil
    local function active_lang(bufnr)
      -- `vim.treesitter.start()` replaces an existing highlighter without disposing it.
      local highlighter = vim.treesitter.highlighter.active[bufnr]
      return highlighter and highlighter.tree:lang() or nil
    end

    ---@param bufnr                      integer
    ---@return nil
    local function configure_windows(bufnr)
      local lang = active_lang(bufnr) ---@type string|nil
      if lang == nil or vim.treesitter.query.get(lang, "folds") == nil then
        return
      end

      for _, winnr in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_is_valid(winnr) and vim.api.nvim_win_get_buf(winnr) == bufnr then
          local foldexpr = vim.api.nvim_get_option_value("foldexpr", { win = winnr }) ---@type string
          if foldexpr ~= "v:lua.vim.lsp.foldexpr()" and foldexpr ~= "v:lua.vim.treesitter.foldexpr()" then
            vim.api.nvim_set_option_value(
              "foldexpr",
              "v:lua.vim.treesitter.foldexpr()",
              { win = winnr, scope = "local" }
            )
          end
        end
      end
    end

    ---@param bufnr                      integer
    ---@return nil
    local function configure(bufnr)
      vim.api.nvim_set_option_value("indentexpr", "v:lua.require'nvim-treesitter'.indentexpr()", { buf = bufnr })
      configure_windows(bufnr)
    end

    ---@param bufnr                      integer
    ---@return nil
    local function activate(bufnr)
      local lang = resolve_lang(bufnr) ---@type string|nil
      if lang == nil then
        return
      end

      local current_lang = active_lang(bufnr) ---@type string|nil
      if current_lang ~= lang then
        if not vim.treesitter.language.add(lang) then
          return
        end
        if current_lang ~= nil then
          vim.treesitter.stop(bufnr)
        end
        vim.treesitter.start(bufnr, lang)
      end
      configure(bufnr)
    end

    vim.api.nvim_create_autocmd("FileType", {
      group = augroup,
      pattern = ensure_filetypes,
      callback = function(event)
        activate(event.buf)
      end,
    })

    vim.api.nvim_create_autocmd("BufWinEnter", {
      group = augroup,
      callback = function(event)
        activate(event.buf)
      end,
    })

    -- Buffers shown before the plugin loaded, such as files from the command line, missed their FileType. Start
    -- them on the next tick, so that a broken parser or query cannot fail the plugin load.
    vim.schedule(function()
      for _, winnr in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_is_valid(winnr) then
          activate(vim.api.nvim_win_get_buf(winnr))
        end
      end
    end)
  end,
}

return M

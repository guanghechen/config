require("dot.autocmd")
pcall(require, "ark.vendor.local.autocmd")

dot.setup_context()
require("ark.vendor.neovim.option")
require("ark.vendor.neovim.keymap")
pcall(require, "ark.vendor.local.option")
pcall(require, "ark.vendor.local.keymap")

era.dressing.setup({
  -- Seed window defaults before UI setup can create or focus other windows.
  "statuscolumn",
  "notifier",
  "ui_attach",
  "im",
})
require("era.command")

if dot.path.is_git_repo() then
  -- It attaches the buffers loaded by then; the first screen comes first.
  vim.schedule(function()
    era.m.git.setup()
  end)
end

require("era.plugin")
pcall(require, "ark.vendor.local.plugin")

vim.schedule(function()
  era.dressing.setup({
    -- Status and navigation lines.
    "statusline",
    "tabline",
    "winline",

    -- Whitespace and window guides.
    "trailspace",
    "virtcolumn",
    "winsep",

    -- Buffer syntax and structure.
    "commentstring",
    "foldtext",
    "hipattern",
    "indentline",
    "indentscope",
    "pairs",
    "treesitter_context",
    "dim",
    "whichkey",

    -- Scrolling behavior.
    "scroll",
  })

  era.m.input.dressing()
  era.m.lsp.dressing()
  era.m.select.dressing()
  era.m.image.dressing()
  era.m.paste.dressing()
  era.keystroke.cmp.setup()
  era.keystroke.pairs.setup()
  era.keystroke.splitjoin.setup()
  era.keystroke.surrounds.setup()
  era.keystroke.textobject.setup()

  pcall(require, "ark.vendor.local.dressing")

  dot.setup_diagnostics()
  dot.context.watch_changes()
end)

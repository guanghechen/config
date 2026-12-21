vim.opt_local.backupcopy = "yes"
vim.opt_local.formatoptions:append("t")
vim.opt_local.linebreak = true
vim.opt_local.shiftwidth = 2
vim.opt_local.softtabstop = 2
vim.opt_local.tabstop = 2
vim.opt_local.textwidth = 0
vim.opt_local.wrap = true
vim.opt_local.wrapmargin = 0

local bufnr = vim.api.nvim_get_current_buf()
local K = dot.command.definitions

-- Log files, which take the text filetype, often carry JSON on a line.
vim.keymap.set("n", "K", function()
  K.log.preview_json_normal:execute(nil, nil, true)
end, {
  buf = bufnr,
  desc = "log: Preview JSON from current line",
  noremap = true,
  silent = true,
})

vim.keymap.set("x", "K", function()
  K.log.preview_json_visual:execute(nil, nil, true)
end, {
  buf = bufnr,
  desc = "log: Preview JSON from selection",
  noremap = true,
  silent = true,
})

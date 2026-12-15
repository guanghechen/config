local harness = require("__test__.support.harness")
local t = harness.new()

t:patch_global("yoz", require("yoz"))
t:patch_global("stl", require("stl"))
t:patch_global("dot", require("dot"))

local namespace = vim.api.nvim_create_namespace("__test__.dot.init") ---@type integer
local virt_lines = dot.context.lsp.diagnostics_virt_lines ---@type stl.c.Observable

dot.setup_diagnostics()

---Rows of the buffer that show `field` in the extmark namespace `key` of the diagnostic namespace.
---@param bufnr                         integer
---@param key                           "virt_text_ns"|"virt_lines_ns"
---@param field                         "virt_text"|"virt_lines"
---@return string
local function rows(bufnr, key, field)
  local ns = vim.diagnostic.get_namespace(namespace).user_data[key] ---@type integer|nil
  local result = {} ---@type integer[]
  for _, extmark in ipairs(ns and vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true }) or {}) do
    if extmark[4][field] ~= nil then
      result[#result + 1] = extmark[2]
    end
  end
  return table.concat(result, ",")
end

---Switches the virtual lines and waits until the scheduled configuration applies.
---@param enabled                       boolean
---@return nil
local function switch_virt_lines(enabled)
  virt_lines:next(enabled)
  t.wait_until(function()
    return (vim.diagnostic.config().virtual_lines ~= false) == enabled
  end, 1000, "diagnostic configuration")
end

---Opens a buffer with diagnostics on rows 0, 2 and 4 and the cursor on row 2.
---@return integer
local function open()
  local bufnr = t:buffer({ "a", "b", "c", "d", "e" }, { current = true })
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  vim.diagnostic.set(namespace, bufnr, {
    { lnum = 0, col = 0, message = "problem 0", severity = vim.diagnostic.severity.ERROR },
    { lnum = 2, col = 0, message = "problem 2", severity = vim.diagnostic.severity.ERROR },
    { lnum = 4, col = 0, message = "problem 4", severity = vim.diagnostic.severity.ERROR },
  })
  return bufnr
end

t:test("virtual text leaves the cursor line to the virtual lines", function()
  switch_virt_lines(true)
  t.assert_eq(false, vim.diagnostic.config().virtual_text.current_line, "virtual text current_line")
  local bufnr = open()

  vim.api.nvim_exec_autocmds("CursorHold", { buf = bufnr })
  t.assert_eq("0,4", rows(bufnr, "virt_text_ns", "virt_text"), "virtual text at rest")
  t.assert_eq("2", rows(bufnr, "virt_lines_ns", "virt_lines"), "virtual lines at rest")

  -- Until the virtual lines follow on CursorHold, the new cursor line keeps its virtual text.
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buf = bufnr })
  t.assert_eq("0,2,4", rows(bufnr, "virt_text_ns", "virt_text"), "virtual text after a move")
  t.assert_eq("", rows(bufnr, "virt_lines_ns", "virt_lines"), "virtual lines after a move")

  vim.api.nvim_exec_autocmds("CursorHold", { buf = bufnr })
  t.assert_eq("0,2", rows(bufnr, "virt_text_ns", "virt_text"), "virtual text at the new rest")
  t.assert_eq("4", rows(bufnr, "virt_lines_ns", "virt_lines"), "virtual lines at the new rest")
end)

t:test("without virtual lines virtual text stays on every line", function()
  switch_virt_lines(false)
  t:defer(function()
    switch_virt_lines(true)
  end)
  t.assert_eq(nil, vim.diagnostic.config().virtual_text.current_line, "virtual text current_line")
  local bufnr = open()

  vim.api.nvim_exec_autocmds("CursorHold", { buf = bufnr })
  t.assert_eq("0,2,4", rows(bufnr, "virt_text_ns", "virt_text"), "virtual text")
  t.assert_eq("", rows(bufnr, "virt_lines_ns", "virt_lines"), "virtual lines")
end)

t:run()

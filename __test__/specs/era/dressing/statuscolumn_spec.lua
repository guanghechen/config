local harness = require("__test__.support.harness")

local t = harness.new()

---@param callback                     function
---@param name                         string
---@return any, integer
local function get_upvalue(callback, name)
  local index = 1
  while true do
    local upvalue_name, value = debug.getupvalue(callback, index)
    if upvalue_name == nil then
      break
    end
    if upvalue_name == name then
      return value, index
    end
    index = index + 1
  end
  error("missing upvalue: " .. name)
end

---@return fun(winnr: integer, bufnr: integer, lnum: integer, wanted: era.dressing.statuscolumn.IWanted): era.dressing.statuscolumn.ISign[]
local function load_line_signs()
  local Statuscolumn = assert(loadfile("lua/era/dressing/statuscolumn.lua"))()
  local render = get_upvalue(Statuscolumn.statuscolumn, "statuscolumn") ---@type function
  local line_signs = get_upvalue(render, "line_signs") ---@type function
  return line_signs
end

local function setup_window()
  local previous_global = vim.api.nvim_get_option_value("statuscolumn", { scope = "global" })
  t:defer(function()
    vim.api.nvim_set_option_value("statuscolumn", previous_global, { scope = "global" })
  end)
  local bufnr = t:buffer()
  local winnr = t:window(bufnr, { split = "right" }, true)
  return winnr, bufnr
end

t:test("dressing initializes once and preserves later window and global overrides", function()
  t:patch_global("era", { dressing = { statuscolumn = {
    statuscolumn = function()
      return ""
    end,
  } } })
  local other_winnr = vim.api.nvim_get_current_win()
  local previous_local = vim.api.nvim_get_option_value("statuscolumn", { win = other_winnr, scope = "local" })
  t:defer(function()
    vim.api.nvim_set_option_value("statuscolumn", previous_local, { win = other_winnr, scope = "local" })
  end)
  vim.api.nvim_set_option_value("statuscolumn", "other window", { win = other_winnr, scope = "local" })
  local winnr = setup_window()
  local Statuscolumn = assert(loadfile("lua/era/dressing/statuscolumn.lua"))()
  local expression = "%!v:lua.era.dressing.statuscolumn.statuscolumn()"

  Statuscolumn.dressing()
  t.assert_eq(expression, vim.api.nvim_get_option_value("statuscolumn", { scope = "global" }), "global default")
  t.assert_eq(
    expression,
    vim.api.nvim_get_option_value("statuscolumn", { win = winnr, scope = "local" }),
    "current window"
  )
  t.assert_eq("other window", vim.api.nvim_get_option_value("statuscolumn", { win = other_winnr, scope = "local" }))

  vim.api.nvim_set_option_value("statuscolumn", "", { win = winnr, scope = "local" })
  vim.api.nvim_set_option_value("statuscolumn", "later global", { scope = "global" })
  Statuscolumn.dressing()
  t.assert_eq(
    "",
    vim.api.nvim_get_option_value("statuscolumn", { win = winnr, scope = "local" }),
    "cleared window column"
  )
  t.assert_eq(
    "later global",
    vim.api.nvim_get_option_value("statuscolumn", { scope = "global" }),
    "later global default"
  )
end)

t:test("rendering and fold-click callbacks resolve through the dressing namespace", function()
  t:patch_global("era", require("era"))
  t:patch_table(package.loaded, "era.dressing.statuscolumn", nil)
  local winnr, bufnr = setup_window()
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "first", "second" })
  vim.api.nvim_set_option_value("number", true, { win = winnr })
  vim.api.nvim_set_option_value("relativenumber", false, { win = winnr })
  vim.api.nvim_set_option_value("signcolumn", "no", { win = winnr })
  vim.api.nvim_set_option_value("foldcolumn", "0", { win = winnr })

  t.assert_eq("era.dressing.statuscolumn", era.dressing.__mods.statuscolumn, "module registration")
  local Statuscolumn = era.dressing.statuscolumn
  local render = Statuscolumn.statuscolumn
  local rendered
  t:patch_table(Statuscolumn, "statuscolumn", function()
    rendered = render()
    return rendered
  end)

  Statuscolumn.dressing()
  local expression = vim.api.nvim_get_option_value("statuscolumn", { win = winnr, scope = "local" })
  local result = vim.api.nvim_eval_statusline(expression, { winid = winnr, use_statuscol_lnum = 2 })
  t.assert_eq("2", vim.trim(result.str), "native statuscolumn evaluation")
  t.assert_true(
    rendered:find("%@v:lua.era.dressing.statuscolumn.click_fold@", 1, true) == 1,
    "fold-click callback path"
  )
  t.assert_eq("function", type(era.dressing.statuscolumn.click_fold), "fold-click callback resolves")
end)

t:test("caches live for one redraw", function()
  local on_start ---@type function|nil
  t:patch_table(vim.api, "nvim_set_decoration_provider", function(_, opts)
    on_start = opts.on_start
  end)
  local scan_count = 0
  t:patch_table(vim.api, "nvim_buf_get_extmarks", function()
    scan_count = scan_count + 1
    return {}
  end)
  t:patch_table(vim.fn, "getmarklist", function()
    return {}
  end)
  t:patch_table(vim.api, "nvim_win_get_buf", function()
    return 1
  end)
  local option_reads = 0
  t:patch_table(vim.api, "nvim_get_option_value", function(name)
    option_reads = option_reads + 1
    if name == "signcolumn" then
      return "yes"
    end
    if name == "foldcolumn" then
      return "0"
    end
    return false
  end)

  vim.g.statusline_winid = 1
  local Statuscolumn = assert(loadfile("lua/era/dressing/statuscolumn.lua"))()

  Statuscolumn.statuscolumn()
  local reads = option_reads
  Statuscolumn.statuscolumn()
  t.assert_eq(reads, option_reads, "cached render within a redraw")
  t.assert_eq(1, scan_count, "sign scans within a redraw")

  t.assert_true(assert(on_start)() ~= false, "provider keeps receiving the windows of the redraw")
  Statuscolumn.statuscolumn()
  t.assert_true(option_reads > reads, "render after the next redraw starts")
  t.assert_eq(2, scan_count, "sign scans after the next redraw starts")
end)

t:test("sign scans cover only the rows a window draws", function()
  local provider ---@type table|nil
  t:patch_table(vim.api, "nvim_set_decoration_provider", function(_, opts)
    provider = opts
  end)
  local scans = {} ---@type string[]
  t:patch_table(vim.api, "nvim_buf_get_extmarks", function(_, _, start, finish)
    scans[#scans + 1] = start[1] .. "-" .. finish[1]
    return {}
  end)
  t:patch_table(vim.fn, "getmarklist", function()
    return {}
  end)

  local line_signs = load_line_signs()
  local wanted = { sign = true, git = true, mark = true, fold = false }
  assert(provider).on_win(nil, 1, 1, 10, 40)
  line_signs(1, 1, 11, wanted)
  line_signs(1, 1, 41, wanted)
  line_signs(1, 1, 61, wanted)
  line_signs(1, 1, 61, wanted)

  t.assert_eq("10-40,60-60", table.concat(scans, ","), "drawn rows, then a row beyond them once")
end)

t:test("a sign of one wide character fills the two-cell sign column without extra padding", function()
  local Statuscolumn = assert(loadfile("lua/era/dressing/statuscolumn.lua"))()
  local render = get_upvalue(Statuscolumn.statuscolumn, "statuscolumn") ---@type function
  local get_icon = get_upvalue(render, "get_icon") ---@type fun(sign: era.dressing.statuscolumn.ISign): string
  -- Neovim reports a narrow sign padded to two cells; a fold sign of one narrow cell is padded here.
  for _, text in ipairs({ "🔴", "界", "E ", "▎" }) do
    local icon = get_icon({ text = text, type = "sign" }) ---@type string
    t.assert_eq(2, vim.api.nvim_strwidth(icon), "cells of " .. text)
  end
end)

t:test("shares complete sign data across components", function()
  local scan_count = 0
  t:patch_table(vim.api, "nvim_buf_get_extmarks", function()
    scan_count = scan_count + 1
    return {
      { 1, 0, 0, { sign_text = "S ", sign_hl_group = "DiagnosticSignError", priority = 100 } },
      { 2, 0, 0, { sign_text = "G ", sign_hl_group = "m_git_sign_add", priority = 10 } },
    }
  end)
  t:patch_table(vim.fn, "getmarklist", function()
    return {}
  end)

  local line_signs = load_line_signs()
  local git_signs = line_signs(1, 1, 1, { sign = false, git = true, mark = false, fold = false })
  local all_signs = line_signs(1, 1, 1, { sign = true, git = true, mark = false, fold = false })

  t.assert_eq(1, scan_count, "window sign scan count")
  t.assert_eq(1, #git_signs, "filtered sign count")
  t.assert_eq("git", git_signs[1].type, "filtered sign type")
  t.assert_eq(2, #all_signs, "complete sign count")
  t.assert_eq("sign", all_signs[1].type, "highest priority sign type")
  t.assert_eq("git", all_signs[2].type, "lower priority sign type")
end)

t:test("does not append fold signs to cached sign arrays", function()
  t:patch_global("stl", {
    icon = {
      fillchars = { foldclose = ">", foldopen = "v" },
    },
  })
  t:patch_table(vim.api, "nvim_buf_get_extmarks", function()
    return {
      { 1, 0, 0, { sign_text = "S ", sign_hl_group = "DiagnosticSignError", priority = 100 } },
    }
  end)
  t:patch_table(vim.fn, "getmarklist", function()
    return {}
  end)

  local line_signs = load_line_signs()
  local fold_sign = get_upvalue(line_signs, "fold_sign") ---@type function
  local _, fold_info_index = get_upvalue(fold_sign, "fold_info")
  debug.setupvalue(fold_sign, fold_info_index, function()
    return { start = 1, level = 1, llevel = 1, lines = 0 }
  end)

  local wanted = { sign = true, git = true, mark = true, fold = true }
  local first_signs = line_signs(1, 1, 1, wanted)
  local second_signs = line_signs(2, 1, 1, wanted)

  t.assert_eq(2, #first_signs, "first render sign count")
  t.assert_eq(2, #second_signs, "second render sign count")
  t.assert_false(first_signs == second_signs, "render-local sign arrays")
end)

t:test("a single left click on a fold sign toggles the fold, and other clicks only move the cursor", function()
  t:patch_global("era", require("era"))
  t:patch_global("stl", { icon = { fillchars = { foldclose = ">", foldopen = "v" } } })
  local winnr, bufnr = setup_window()
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "one", "  two", "  three", "four", "five" })
  vim.api.nvim_set_option_value("number", true, { win = winnr })
  vim.api.nvim_set_option_value("foldcolumn", "1", { win = winnr })
  vim.api.nvim_set_option_value("foldmethod", "manual", { win = winnr })
  vim.cmd("2,3fold")
  vim.cmd("normal! zR")
  local textoff = vim.fn.getwininfo(winnr)[1].textoff ---@type integer
  ---@param line                        integer
  ---@param wincol                      integer
  ---@param clicks                      integer
  ---@param button                      string
  ---@param mods                        string
  ---@return integer, integer
  local function click(line, wincol, clicks, button, mods)
    vim.api.nvim_win_set_cursor(winnr, { 5, 0 })
    vim.cmd("normal! zR")
    t:patch_table(vim.fn, "getmousepos", function()
      return { winid = winnr, line = line, wincol = wincol }
    end)
    era.dressing.statuscolumn.click_fold(0, clicks, button, mods)
    return vim.api.nvim_win_get_cursor(winnr)[1], vim.fn.foldclosed(2)
  end

  t.assert_same({ 2, 2 }, { click(2, textoff, 1, "l", "    ") }, "the sign of the fold's first line")
  t.assert_same({ 2, -1 }, { click(2, 1, 1, "l", "    ") }, "the number")
  t.assert_same({ 3, -1 }, { click(3, textoff, 1, "l", "    ") }, "a line inside the fold, which shows no sign")
  t.assert_same({ 2, -1 }, { click(2, textoff, 2, "l", "    ") }, "a double click")
  t.assert_same({ 2, -1 }, { click(2, textoff, 1, "l", "c   ") }, "a click with a modifier")
  t.assert_same({ 5, -1 }, { click(2, textoff, 1, "r", "    ") }, "a right click")
end)

t:test("Git signs color the line number, except the untracked sign every line of an untracked file carries", function()
  t:patch_global("__statuscolumn_spec", assert(loadfile("lua/era/dressing/statuscolumn.lua"))())
  local winnr, bufnr = setup_window()
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "untracked", "added" })
  vim.api.nvim_set_option_value("number", true, { win = winnr })
  vim.api.nvim_set_option_value("relativenumber", false, { win = winnr })
  vim.api.nvim_set_option_value("signcolumn", "yes", { win = winnr })
  vim.api.nvim_set_option_value("foldcolumn", "0", { win = winnr })
  local ns = vim.api.nvim_create_namespace("__test__.statuscolumn.git_number") ---@type integer
  vim.api.nvim_buf_set_extmark(bufnr, ns, 0, 0, { sign_text = "┆", sign_hl_group = "m_git_sign_untracked" })
  vim.api.nvim_buf_set_extmark(bufnr, ns, 1, 0, { sign_text = "┃", sign_hl_group = "m_git_sign_add" })

  local expression = "%!v:lua.__statuscolumn_spec.statuscolumn()" ---@type string
  ---@param lnum                        integer
  ---@param text                        string
  ---@return string|nil
  local function group_at(lnum, text)
    local result =
      vim.api.nvim_eval_statusline(expression, { winid = winnr, use_statuscol_lnum = lnum, highlights = true })
    local col = assert(result.str:find(text, 1, true), text) - 1 ---@type integer
    local group = nil ---@type string|nil
    for _, highlight in ipairs(result.highlights) do
      if highlight.start <= col then
        group = highlight.group
      end
    end
    return group
  end

  t.assert_eq("m_git_sign_untracked", group_at(1, "┆"), "untracked sign")
  t.assert_true(group_at(1, "1") ~= "m_git_sign_untracked", "untracked line number")
  t.assert_eq("m_git_sign_add", group_at(2, "┃"), "added sign")
  t.assert_eq("m_git_sign_add", group_at(2, "2"), "added line number")
end)

t:run()

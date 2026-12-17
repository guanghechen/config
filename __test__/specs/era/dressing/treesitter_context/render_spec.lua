local Grid = require("__test__.support.ui_grid")
local UI = require("__test__.support.ui")
local t = require("__test__.support.harness").new()

-- A child Nvim with the full runtime, showing a Lua buffer with a function header on row 3 and an `if` on row 35,
-- scrolled to row 50, where `show(rows)` puts the context of `rows` (0-based) at the top of the window through the
-- render module alone; `floats()` lists the context floats.
---@param setup                         ?string Lua run in the child first.
---@return __test__.support.UI ui
---@return table grid
---@return integer top The screen row of the window's first text row.
local function start(setup)
  local ui = UI.open(t)
  local grid = Grid.new(ui)
  ui:start({ width = 80, height = 42, runtime = "ark" })
  ui:lua(
    [=[
    local setup = ...
    vim.o.number = true
    vim.o.signcolumn = "no"
    vim.o.scrolloff = 0
    vim.o.list = false
    local lines = { "local M = {}", "", "function M.outer(a, b)", "  local x = 1" }
    for i = 1, 30 do
      lines[#lines + 1] = ("  local v%d = %d"):format(i, i)
    end
    lines[#lines + 1] = "  if a then"
    for i = 1, 40 do
      lines[#lines + 1] = ("    print(%d)"):format(i)
    end
    vim.list_extend(lines, { "  end", "end", "return M" })
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.filetype = "lua"
    vim.treesitter.start(0, "lua")
    vim.fn.winrestview({ topline = 50, lnum = 60 })
    source_winnr = vim.api.nvim_get_current_win()
    source_bufnr = vim.api.nvim_get_current_buf()
    log = {}
    render = require("era.dressing.treesitter_context.render")
    function show(rows)
      local info = vim.fn.getwininfo(source_winnr)[1]
      local lines, highlights = {}, {}
      for index, row in ipairs(rows) do
        lines[index] = ("%3d "):format(row + 1)
      end
      render.show(source_winnr, vim.api.nvim_win_get_buf(source_winnr), rows, {
        textoff = info.textoff,
        width = info.width,
        leftcol = info.leftcol,
        gutter = { lines = lines, highlights = highlights },
      })
    end
    function floats()
      local result = {}
      for _, winnr in ipairs(vim.api.nvim_list_wins()) do
        if vim.w[winnr].wintype == "ux:treesitter-context" then
          local config = vim.api.nvim_win_get_config(winnr)
          result[#result + 1] = { winnr = winnr, bufnr = vim.api.nvim_win_get_buf(winnr), hidden = config.hide == true }
        end
      end
      table.sort(result, function(a, b) return a.winnr < b.winnr end)
      return result
    end
    if setup then
      assert(loadstring(setup))()
    end
  ]=],
    setup
  )
  local top = ui:lua("local info = vim.fn.getwininfo(source_winnr)[1]; return info.winrow - 1 + info.winbar") ---@type integer
  return ui, grid, top
end

---@param grid                          table
---@param row                           integer
---@return string
local function screen_row(grid, row)
  local cells = grid.grids[1].rows[row + 1] ---@type table[]
  local text = {} ---@type string[]
  for col = 1, #cells do
    text[col] = cells[col][1]
  end
  return (table.concat(text):gsub("%s+$", ""))
end

t:test("each context row shows its row of the source buffer at the top of the window", function()
  local ui, grid, top = start()
  ui:lua("show({ 2, 34 })")

  ui:wait_until(function()
    return screen_row(grid, top) == "  3 function M.outer(a, b)"
  end, 5000, "the first row")
  t.assert_eq(" 35   if a then", screen_row(grid, top + 1), "the second row")
  t.assert_eq(" 52     print(17)", screen_row(grid, top + 2), "the window's rows under the context")
  local shown = 0 ---@type integer
  for _, float in ipairs(ui:lua("return floats()")) do
    if not float.hidden and float.bufnr == ui:lua("return source_bufnr") then
      shown = shown + 1
    end
  end
  t.assert_eq(2, shown, "one float of the source buffer per row")
end)

t:test("context rows sit under the winbar", function()
  local ui, grid, top = start("vim.wo.winbar = 'WINBAR'")
  ui:lua("show({ 2 })")

  ui:wait_until(function()
    return screen_row(grid, top) == "  3 function M.outer(a, b)"
  end, 5000, "the row below the winbar")
  t.assert_eq("WINBAR", screen_row(grid, top - 1), "winbar")
end)

t:test("decorations of the source buffer draw in the context rows", function()
  local ui, grid = start([[
    vim.api.nvim_set_hl(0, "ProbeHl", { fg = "#ff0000" })
    local namespace = vim.api.nvim_create_namespace("probe")
    vim.api.nvim_buf_set_extmark(0, namespace, 2, 0, { end_col = 8, hl_group = "ProbeHl" })
    drawn = {}
    vim.api.nvim_set_decoration_provider(namespace, {
      on_win = function(_, winnr, bufnr, toprow)
        drawn[#drawn + 1] = { winnr = winnr, bufnr = bufnr, toprow = toprow }
      end,
    })
  ]])
  ui:lua("show({ 2 })")

  local at = ui:wait_until(function()
    return grid:find("function M.outer")
  end, 5000, "the row shows")
  t.assert_eq(0xff0000, at.highlight.foreground, "extmark highlight")
  t.assert_true(
    ui:lua([[
      for _, entry in ipairs(drawn) do
        if vim.w[entry.winnr].wintype == "ux:treesitter-context" and entry.bufnr == source_bufnr and entry.toprow == 2 then
          return true
        end
      end
      return false
    ]]),
    "the provider draws the float with the source buffer"
  )
end)

t:test("the last context row takes the bottom highlight", function()
  local ui, grid = start([[
    vim.api.nvim_set_hl(0, "TreesitterContext", { bg = "#101010" })
    vim.api.nvim_set_hl(0, "TreesitterContextBottom", { bg = "#101010", underline = true })
  ]])
  ui:lua("show({ 2, 34 })")

  local bottom = ui:wait_until(function()
    return grid:find("if a then")
  end, 5000, "both rows")
  t.assert_nil(grid:find("function M.outer").highlight.underline, "first row")
  t.assert_true(bottom.highlight.underline == true, "last row")
end)

t:test("context rows take the window's horizontal scroll", function()
  local ui, grid, top = start("vim.wo.wrap = false; vim.fn.winrestview({ lnum = 60, col = 12, leftcol = 4 })")
  ui:lua("show({ 2 })")

  ui:wait_until(function()
    return screen_row(grid, top) == "  3 tion M.outer(a, b)"
  end, 5000, "the row scrolls with the window")
end)

t:test("floats hide for fewer rows and come back for more", function()
  local ui, grid, top = start()
  ui:lua("show({ 2, 34 })")
  local before = ui:lua("return floats()") ---@type table[]
  t.assert_eq(3, #before, "two rows and the gutter")

  ui:lua("show({ 2 })")
  local hidden = 0 ---@type integer
  for _, float in ipairs(ui:lua("return floats()")) do
    hidden = hidden + (float.hidden and 1 or 0)
  end
  t.assert_eq(1, hidden, "the second row's float hides")

  ui:lua("show({ 2, 34 })")
  ui:wait_until(function()
    return screen_row(grid, top + 1) == " 35   if a then"
  end, 5000, "both rows again")
  t.assert_same(
    vim.tbl_map(function(float)
      return float.winnr
    end, before),
    vim.tbl_map(function(float)
      return float.winnr
    end, ui:lua("return floats()")),
    "the same floats"
  )
end)

t:test("a float shows its row again after an edit above moved its text", function()
  local ui, grid, top = start()
  ui:lua("show({ 2, 34 })")
  ui:wait_until(function()
    return screen_row(grid, top + 1) == " 35   if a then"
  end, 5000, "both rows")

  -- Six rows above row 34 push the if down to row 40; Neovim moves the float's topline along with it.
  ui:lua("vim.api.nvim_buf_set_lines(source_bufnr, 10, 10, false, { '', '', '', '', '', '' }); show({ 2, 34 })")
  ui:wait_until(function()
    return screen_row(grid, top + 1) == " 35   local v25 = 25"
  end, 5000, "row 34 as it is now")
end)

t:test("floats leave diff and binding of their window off and set no option events", function()
  local ui = start([[
    vim.wo.diff = true
    vim.wo.scrollbind = true
    vim.wo.cursorbind = true
    vim.api.nvim_create_autocmd("OptionSet", {
      callback = function(event)
        log[#log + 1] = event.match
      end,
    })
  ]])
  ui:lua("show({ 2, 34 })")

  local options = ui:lua([[
    local result = {}
    for _, float in ipairs(floats()) do
      for _, name in ipairs({ "diff", "scrollbind", "cursorbind" }) do
        if vim.api.nvim_get_option_value(name, { win = float.winnr }) then
          result[#result + 1] = name
        end
      end
    end
    return result
  ]])
  t.assert_same({}, options, "options on in a float")
  t.assert_same({}, ui:lua("return log"), "OptionSet")
end)

t:test("closing reports WinClosed of each float and hides the source buffer, and deletes the gutter buffer", function()
  local ui = start([[
    vim.api.nvim_create_autocmd({ "WinClosed", "BufHidden" }, {
      callback = function(event)
        log[#log + 1] = event.event == "WinClosed" and tonumber(event.match) or ("hidden:" .. event.buf)
      end,
    })
  ]])
  ui:lua("show({ 2, 34 })")
  local winnrs = vim.tbl_map(function(float)
    return float.winnr
  end, ui:lua("return floats()"))
  local gutter_bufnrs = ui:lua([[
    local result = {}
    for _, float in ipairs(floats()) do
      if float.bufnr ~= source_bufnr then
        result[#result + 1] = float.bufnr
      end
    end
    return result
  ]])

  -- Another buffer in the window leaves the floats as the last windows of the source buffer.
  ui:lua([[
    vim.api.nvim_win_set_buf(source_winnr, vim.api.nvim_create_buf(true, false))
    render.close(source_winnr)
  ]])
  ui:wait_until(function()
    return #ui:lua("return floats()") == 0
  end, 5000, "the floats close")
  local log = ui:lua("return log") ---@type any[]
  for _, winnr in ipairs(winnrs) do
    t.assert_true(vim.tbl_contains(log, winnr), "WinClosed of float " .. winnr)
  end
  t.assert_true(vim.tbl_contains(log, "hidden:" .. ui:lua("return source_bufnr")), "BufHidden of the source")
  t.assert_eq(1, #gutter_bufnrs, "one gutter buffer")
  t.assert_false(ui:lua("return vim.api.nvim_buf_is_valid(...)", gutter_bufnrs[1]), "the gutter buffer is deleted")
end)

t:run()

local Grid = require("__test__.support.ui_grid")
local UI = require("__test__.support.ui")
local t = require("__test__.support.harness").new()

-- A child Nvim with the full runtime and this module, showing a Lua buffer with a function header on row 3 and an `if`
-- on row 35; `floats()` counts the shown context floats, `all_floats()` every one of them.
---@param setup                         ?string Lua run in the child before the module starts.
---@param height                        ?integer
---@return __test__.support.UI ui
---@return table grid
---@return integer top The screen row of the window's first text row.
local function start(setup, height)
  local ui = UI.open(t)
  local grid = Grid.new(ui)
  ui:start({ width = 80, height = height or 42, runtime = "ark" })
  ui:lua(
    [=[
    local setup = ...
    vim.o.number = true
    vim.o.relativenumber = false
    -- Eligible windows show the configuration's global statuscolumn; this one shows the line numbers alone.
    vim.o.statuscolumn = "%l "
    vim.o.signcolumn = "no"
    vim.o.scrolloff = 0
    vim.o.list = false
    lines = { "local M = {}", "", "function M.outer(a, b)", "  local x = 1" }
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
    source_winnr = vim.api.nvim_get_current_win()
    source_bufnr = vim.api.nvim_get_current_buf()
    log = {}
    function all_floats()
      local result = {}
      for _, tabnr in ipairs(vim.api.nvim_list_tabpages()) do
        for _, winnr in ipairs(vim.api.nvim_tabpage_list_wins(tabnr)) do
          if vim.w[winnr].wintype == "ux:treesitter-context" then
            result[#result + 1] = winnr
          end
        end
      end
      return result
    end
    function floats()
      local count = 0
      for _, winnr in ipairs(all_floats()) do
        if not vim.api.nvim_win_get_config(winnr).hide and vim.api.nvim_win_get_tabpage(winnr) == vim.api.nvim_get_current_tabpage() then
          count = count + 1
        end
      end
      return count
    end
    -- The toggle defaults to on only in a Git repository; these cases need it on wherever the checkout is.
    dot.context.plugin.treesitter_context:next(true)
    if setup then
      assert(loadstring(setup))()
    end
    local context = require("era.dressing.treesitter_context")
    context.dressing()
    context.dressing()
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

---@param ui                            __test__.support.UI
---@param topline                       integer
---@param lnum                          integer
---@return nil
local function view(ui, topline, lnum)
  ui:lua("local topline, lnum = ...; vim.fn.winrestview({ topline = topline, lnum = lnum, col = 4 })", topline, lnum)
  ui:rpc("nvim_input", "<Ignore>")
end

-- What must not show is checked once the view has settled.
---@param ui                            __test__.support.UI
---@return integer
local function settled_floats(ui)
  vim.wait(300)
  return ui:lua("return floats()")
end

t:test("the context follows the toggle and closes in every tab when off", function()
  local ui = start()
  view(ui, 50, 60)
  ui:wait_until(function()
    return ui:lua("return floats()") == 3
  end, 5000, "context shows")
  local group = "guanghechen_era.dressing.treesitter_context" ---@type string
  t.assert_eq(1, ui:lua("return #vim.api.nvim_get_autocmds({ event = 'SafeState', group = ... })", group), "one setup")
  -- A second tab with a context of its own.
  ui:lua("vim.cmd('tab split'); vim.fn.winrestview({ topline = 50, lnum = 60 })")
  ui:rpc("nvim_input", "<Ignore>")
  ui:wait_until(function()
    return ui:lua("return floats()") == 3
  end, 5000, "context in the second tab")

  ui:lua("dot.context.plugin.treesitter_context:next(false)")
  ui:wait_until(function()
    return #ui:lua("return all_floats()") == 0
  end, 5000, "every float of every tab closes")
  view(ui, 51, 61)
  t.assert_eq(0, settled_floats(ui), "nothing follows the view while off")

  ui:lua("dot.context.plugin.treesitter_context:next(true)")
  ui:wait_until(function()
    return ui:lua("return floats()") == 3
  end, 5000, "context shows again")
end)

t:test("floating windows get no context", function()
  local ui = start([[
    vim.api.nvim_open_win(source_bufnr, true, { relative = "editor", row = 1, col = 1, width = 70, height = 36 })
  ]])
  view(ui, 50, 60)
  t.assert_eq(0, settled_floats(ui), "floats")
end)

t:test("windows lower than 30 rows get no context", function()
  local ui = start(nil, 30)
  view(ui, 50, 60)
  t.assert_eq(0, settled_floats(ui), "floats")
end)

t:test("buffers without treesitter highlighting get no context", function()
  local ui = start("vim.treesitter.stop(0)")
  view(ui, 50, 60)
  t.assert_eq(0, settled_floats(ui), "floats")
end)

t:test("the preview window gets no context", function()
  local ui = start("vim.wo.previewwindow = true")
  view(ui, 50, 60)
  t.assert_eq(0, settled_floats(ui), "floats")
end)

t:test("the floats never reach WinScrolled, even when the rows they show change", function()
  local ui = start([[
    -- Two ifs, from row 21 and from row 52, under one function.
    local rows = { "function M.outer(a, b)" }
    for i = 2, 20 do
      rows[#rows + 1] = ("  local v%d = %d"):format(i, i)
    end
    rows[#rows + 1] = "  if a then"
    for i = 22, 50 do
      rows[#rows + 1] = ("    print(%d)"):format(i)
    end
    vim.list_extend(rows, { "  end", "  if b then" })
    for i = 53, 90 do
      rows[#rows + 1] = ("    print(%d)"):format(i)
    end
    vim.list_extend(rows, { "  end", "end" })
    vim.api.nvim_buf_set_lines(0, 0, -1, false, rows)
    vim.api.nvim_create_autocmd("WinScrolled", {
      callback = function()
        for key in pairs(vim.v.event) do
          local winnr = tonumber(key)
          if winnr and vim.w[winnr].wintype == "ux:treesitter-context" then
            log[#log + 1] = winnr
          end
        end
      end,
    })
  ]])
  view(ui, 30, 40)
  ui:wait_until(function()
    return ui:lua("return floats()") == 3
  end, 5000, "the function and the first if")
  local toplines = ui:lua([[
    local result = {}
    for _, winnr in ipairs(all_floats()) do
      result[#result + 1] = vim.fn.line("w0", winnr)
    end
    table.sort(result)
    return result
  ]]) ---@type integer[]

  -- The second float moves from the first if to the second.
  view(ui, 62, 72)
  ui:wait_until(function()
    local now = ui:lua([[
      local result = {}
      for _, winnr in ipairs(all_floats()) do
        result[#result + 1] = vim.fn.line("w0", winnr)
      end
      table.sort(result)
      return result
    ]]) ---@type integer[]
    return vim.tbl_contains(now, 52) and not vim.tbl_contains(now, 21)
  end, 5000, "the second if shows")
  t.assert_true(vim.tbl_contains(toplines, 21), "the first if showed before")
  vim.wait(300)
  t.assert_same({}, ui:lua("return log"), "float windows in v:event")
end)

t:test("closing the window closes its floats, and its buffer hides", function()
  local ui = start([[
    vim.cmd("vsplit")
    vim.api.nvim_win_set_buf(0, vim.api.nvim_create_buf(true, false))
    vim.cmd("wincmd p")
    vim.api.nvim_create_autocmd("BufHidden", {
      callback = function(event)
        log[#log + 1] = event.buf
      end,
    })
  ]])
  view(ui, 50, 60)
  ui:wait_until(function()
    return ui:lua("return floats()") == 3
  end, 5000, "context shows")

  ui:lua("vim.cmd('close')")
  ui:wait_until(function()
    return #ui:lua("return all_floats()") == 0
  end, 5000, "floats close")
  t.assert_true(vim.tbl_contains(ui:lua("return log"), ui:lua("return source_bufnr")), "BufHidden of the source")
end)

t:test("switching buffers closes the floats of the old one and leaves no buffers behind", function()
  local ui, grid, top = start()
  view(ui, 50, 60)
  ui:wait_until(function()
    return ui:lua("return floats()") == 3
  end, 5000, "context shows")
  local count = ui:lua("return #vim.api.nvim_list_bufs()") ---@type integer

  ui:lua([[
    other_bufnr = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_lines(other_bufnr, 0, -1, false, lines)
    vim.bo[other_bufnr].filetype = "lua"
    vim.treesitter.start(other_bufnr, "lua")
  ]])
  for _ = 1, 3 do
    ui:lua("vim.api.nvim_win_set_buf(source_winnr, other_bufnr)")
    ui:wait_until(function()
      return ui:lua("return vim.api.nvim_win_get_buf(source_winnr)") == ui:lua("return other_bufnr")
    end, 5000, "the other buffer")
    view(ui, 50, 60)
    ui:wait_until(function()
      return ui:lua("return floats()") == 3
    end, 5000, "context of the other buffer")
    ui:lua("vim.api.nvim_win_set_buf(source_winnr, source_bufnr)")
    view(ui, 50, 60)
    ui:wait_until(function()
      return ui:lua("return floats()") == 3
    end, 5000, "context of the source again")
  end
  ui:wait_until(function()
    return #ui:lua("return all_floats()") == 3
  end, 5000, "closed floats are gone")
  t.assert_eq(count + 1, ui:lua("return #vim.api.nvim_list_bufs()"), "only the other buffer is new")
  t.assert_eq(" 35   if a then", screen_row(grid, top + 1), "the source context")
end)

t:test("the gutter counts relative numbers from the cursor over closed folds", function()
  local ui, grid, top = start("vim.o.relativenumber = true; vim.o.foldmethod = 'manual'")
  ui:lua("vim.cmd('52,56fold')")
  view(ui, 50, 60)

  ui:wait_until(function()
    return screen_row(grid, top):find("function M.outer", 1, true) ~= nil
  end, 5000, "the header shows")
  -- Row 3 is 57 lines above row 60, and the closed fold of rows 52 to 56 counts as one.
  t.assert_eq(" 53 function M.outer(a, b)", screen_row(grid, top), "header")
  t.assert_eq(" 21   if a then", screen_row(grid, top + 1), "if")
end)

t:test("a click on a context row moves the cursor to the start of that row", function()
  local ui, grid, top = start()
  view(ui, 50, 60)
  ui:wait_until(function()
    return screen_row(grid, top + 1) == " 35   if a then"
  end, 5000, "context shows")

  local textoff = ui:lua("return vim.fn.getwininfo(source_winnr)[1].textoff") ---@type integer
  ui:rpc("nvim_input_mouse", "left", "press", "", 0, top + 1, textoff + 5)
  ui:rpc("nvim_input_mouse", "left", "release", "", 0, top + 1, textoff + 5)
  ui:wait_until(function()
    return ui:lua("return vim.api.nvim_win_get_cursor(0)[1]") == 35
  end, 5000, "cursor on the if row")
  t.assert_eq(0, ui:lua("return vim.api.nvim_win_get_cursor(0)[2]"), "column")
  t.assert_true(
    ui:lua(
      "for _, entry in ipairs(vim.fn.getjumplist()[1]) do if entry.lnum == 60 then return true end end return false"
    ),
    "the previous position is in the jumplist"
  )
end)

t:test("a changed buffer that wipes once hidden gets no context, so leaving it still stops at E37", function()
  -- With 'confirm', the same check asks to save instead.
  local ui = start("vim.o.confirm = false")
  view(ui, 50, 60)
  ui:wait_until(function()
    return ui:lua("return floats()") == 3
  end, 5000, "context shows")
  t.assert_true(ui:lua("return vim.bo[source_bufnr].modified"), "the buffer has changes")

  ui:lua("vim.bo[source_bufnr].bufhidden = 'wipe'")
  ui:rpc("nvim_input", "<Ignore>")
  ui:wait_until(function()
    return #ui:lua("return all_floats()") == 0
  end, 5000, "the floats close, hidden ones too")
  local result = ui:lua([[
    local ok, err = pcall(vim.cmd, "enew")
    return { ok = ok, err = tostring(err), valid = vim.api.nvim_buf_is_valid(source_bufnr) }
  ]]) ---@type table
  t.assert_false(result.ok, "leaving the changed buffer")
  t.assert_true(result.err:find("E37", 1, true) ~= nil, "E37: " .. result.err)
  t.assert_true(result.valid and ui:lua("return vim.bo[source_bufnr].modified"), "the changes stay")
end)

t:test("a float that is the last window of unloading changes stays until they are saved", function()
  local ui = start([[
    warnings = {}
    stl.reporter.warn = function(report)
      if report.from == "era.dressing.treesitter_context.render" then
        warnings[#warnings + 1] = report.details.bufnr
      end
    end
  ]])
  view(ui, 50, 60)
  ui:wait_until(function()
    return ui:lua("return floats()") == 3
  end, 5000, "context shows")

  -- No OptionSet runs, and the window leaves before a refresh, so the floats are the buffer's last windows; 'confirm'
  -- is on, as in the configuration.
  ui:lua("vim.cmd('noautocmd setlocal bufhidden=wipe'); vim.cmd('enew')")
  vim.wait(300)
  -- A prompt to save shows as mode "r?", which does not count as blocking.
  t.assert_eq("n", ui:rpc("nvim_get_mode").mode, "no prompt to save")
  t.assert_true(ui:lua("return vim.bo[source_bufnr].modified"), "the changes stay")
  t.assert_same(
    { { bufnr = ui:lua("return source_bufnr"), hidden = true } },
    ui:lua([[
      local result = {}
      for _, winnr in ipairs(all_floats()) do
        result[#result + 1] = { bufnr = vim.api.nvim_win_get_buf(winnr), hidden = vim.api.nvim_win_get_config(winnr).hide }
      end
      return result
    ]]),
    "one hidden float keeps the buffer"
  )
  -- Each SafeState checks the float again; only the first check reports.
  for _ = 1, 3 do
    ui:rpc("nvim_input", "<Ignore>")
    ui:lua("return true")
  end
  t.assert_same({ ui:lua("return source_bufnr") }, ui:lua("return warnings"), "one report names the buffer")

  ui:lua("vim.bo[source_bufnr].modified = false")
  ui:rpc("nvim_input", "<Ignore>")
  ui:wait_until(function()
    return #ui:lua("return all_floats()") == 0 and not ui:lua("return vim.api.nvim_buf_is_valid(source_bufnr)")
  end, 5000, "the float closes once nothing is lost, and the buffer goes as it wipes")
end)

t:test("closing the window without autocmds leaves no context behind", function()
  local ui = start([[
    vim.cmd("vsplit")
    vim.api.nvim_win_set_buf(0, vim.api.nvim_create_buf(true, false))
    vim.cmd("wincmd p")
  ]])
  view(ui, 50, 60)
  ui:wait_until(function()
    return ui:lua("return floats()") == 3
  end, 5000, "context shows")

  ui:lua("vim.cmd('noautocmd close')")
  ui:rpc("nvim_input", "<Ignore>")
  ui:wait_until(function()
    return #ui:lua("return all_floats()") == 0
  end, 5000, "the floats close")
end)

t:test("a press on the separator beside a context row is left to the separator", function()
  local ui, grid, top = start([[
    vim.cmd("rightbelow vsplit")
    vim.api.nvim_win_set_buf(0, vim.api.nvim_create_buf(true, false))
    vim.cmd("wincmd p")
  ]])
  view(ui, 50, 60)
  -- The screen row holds the other window too.
  ui:wait_until(function()
    return screen_row(grid, top + 1):find(" 35   if a then", 1, true) == 1
  end, 5000, "context shows")
  local info =
    ui:lua("local info = vim.fn.getwininfo(source_winnr)[1]; return { wincol = info.wincol, width = info.width }")
  -- The separator is the screen column right after the window, here on the row of the if. A drag from it resizes the
  -- window; Neovim takes it only when the events come apart, so the press itself is checked.
  local separator = info.wincol - 1 + info.width ---@type integer

  ui:rpc("nvim_input_mouse", "left", "press", "", 0, top + 1, separator)
  ui:rpc("nvim_input_mouse", "left", "release", "", 0, top + 1, separator)
  vim.wait(300)
  t.assert_eq(60, ui:lua("return vim.api.nvim_win_get_cursor(source_winnr)[1]"), "the cursor stays")
end)

t:run()

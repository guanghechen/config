local bootstrap = require("__test__.support.bootstrap")
local harness = require("__test__.support.harness")

local t = harness.new()
local enums = assert(loadfile("lua/stl/e.lua"))()
local maximized = assert(loadfile("lua/dot/state/maximized.lua"))()

local winnr_command = 0 ---@type integer
local forked_winnrs = nil ---@type integer[]|nil

bootstrap.with_runtime(t, {
  dot = {
    state = {
      maximized = maximized,
      status = {
        dirtier_tabline = { mark_dirty = function() end },
        get_winnr_command = function()
          return winnr_command
        end,
      },
    },
    tab = {
      add_buf = function() end,
      resolve = function() end,
    },
    win = {
      fork = function(source_winnr, target_winnr)
        forked_winnrs = { source_winnr, target_winnr }
      end,
    },
  },
  stl = {
    box = require("stl.box"),
    e = enums,
    nvim = {
      fn = {
        is_statusline_visible = function()
          return false
        end,
      },
      win = {
        is_float = function(winnr)
          return vim.api.nvim_win_get_config(winnr).relative ~= ""
        end,
      },
    },
  },
})
-- Every case may report warnings; the case that checks them records its own.
bootstrap.with_reporter(t)

local Maximize = assert(loadfile("lua/era/m/maximize.lua"))()

---@param tabnr                         integer
---@return nil
local function close_tab(tabnr)
  if not vim.api.nvim_tabpage_is_valid(tabnr) or #vim.api.nvim_list_tabpages() <= 1 then
    return
  end
  local tabid = vim.api.nvim_tabpage_get_number(tabnr) ---@type integer
  pcall(vim.api.nvim_cmd, { cmd = "tabclose", args = { tostring(tabid) } }, {})
end

---@param tabnr                         integer
---@param winnr                         integer
---@param bufnr                         integer
---@param created_bufnrs                integer[]
---@param extra_tabnrs                  ?integer[]
---@return nil
local function register_cleanup(tabnr, winnr, bufnr, created_bufnrs, extra_tabnrs)
  t:defer(function()
    local normal = maximized.get_normal() ---@type dot.state.maximized.INormalContext|nil
    if normal ~= nil then
      normal.closing = true
      close_tab(normal.maximize_tabnr)
      pcall(vim.api.nvim_del_augroup_by_id, normal.augroup)
      maximized.clear_normal()
    end

    if vim.api.nvim_tabpage_is_valid(tabnr) then
      vim.api.nvim_set_current_tabpage(tabnr)
      if vim.api.nvim_win_is_valid(winnr) then
        vim.api.nvim_set_current_win(winnr)
        if vim.api.nvim_buf_is_valid(bufnr) then
          vim.api.nvim_win_set_buf(winnr, bufnr)
        end
      end
    end

    for _, extra_tabnr in ipairs(extra_tabnrs or {}) do
      close_tab(extra_tabnr)
    end
    for _, created_bufnr in ipairs(created_bufnrs) do
      if vim.api.nvim_buf_is_valid(created_bufnr) then
        pcall(vim.api.nvim_buf_delete, created_bufnr, { force = true })
      end
    end
    winnr_command = 0
    forked_winnrs = nil
  end)
end

t:test("normal maximize uses a transient tab and syncs final buffer view", function()
  local source_tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  local source_winnr = vim.api.nvim_get_current_win() ---@type integer
  local original_bufnr = vim.api.nvim_win_get_buf(source_winnr) ---@type integer
  local source_bufnr = vim.api.nvim_create_buf(true, true) ---@type integer
  local final_bufnr = vim.api.nvim_create_buf(true, true) ---@type integer
  register_cleanup(source_tabnr, source_winnr, original_bufnr, { source_bufnr, final_bufnr })

  vim.api.nvim_buf_set_lines(source_bufnr, 0, -1, false, { "one", "two", "three" })
  vim.api.nvim_buf_set_lines(final_bufnr, 0, -1, false, { "1", "2", "3", "4", "5", "6" })
  vim.api.nvim_win_set_buf(source_winnr, source_bufnr)
  vim.api.nvim_win_set_cursor(source_winnr, { 2, 0 })
  t.assert_false(vim.t[source_tabnr].tabtype == enums.TabTypeEnum.MAXIMIZE, "initial source tabtype")

  winnr_command = source_winnr
  Maximize.toggle()

  local normal = maximized.get_normal() ---@type dot.state.maximized.INormalContext|nil
  t.assert_true(normal ~= nil, "normal context")
  ---@cast normal dot.state.maximized.INormalContext
  t.assert_true(normal.maximize_tabnr ~= source_tabnr, "separate maximize tab")
  t.assert_eq(enums.TabTypeEnum.MAXIMIZE, vim.t[normal.maximize_tabnr].tabtype, "maximize tabtype")
  t.assert_eq(1, #vim.api.nvim_tabpage_list_wins(normal.maximize_tabnr), "maximize window count")
  t.assert_eq(source_bufnr, vim.api.nvim_win_get_buf(normal.maximize_winnr), "shared source buffer")
  local forks = assert(forked_winnrs)
  t.assert_eq(source_winnr, forks[1], "forked source window metadata")
  t.assert_eq(normal.maximize_winnr, forks[2], "forked maximize window metadata")
  t.assert_false(vim.t[source_tabnr].tabtype == enums.TabTypeEnum.MAXIMIZE, "open source tabtype")

  vim.api.nvim_win_set_buf(normal.maximize_winnr, final_bufnr)
  vim.api.nvim_win_set_cursor(normal.maximize_winnr, { 5, 0 })
  winnr_command = normal.maximize_winnr
  Maximize.toggle()

  t.assert_eq(source_tabnr, vim.api.nvim_get_current_tabpage(), "restored source tab")
  t.assert_eq(source_winnr, vim.api.nvim_get_current_win(), "restored source window")
  t.assert_eq(final_bufnr, vim.api.nvim_win_get_buf(source_winnr), "synced final buffer")
  t.assert_eq(5, vim.api.nvim_win_get_cursor(source_winnr)[1], "synced final view")
  t.assert_false(vim.api.nvim_tabpage_is_valid(normal.maximize_tabnr), "closed maximize tab")
  t.assert_nil(maximized.get_normal(), "cleared normal context")
  t.assert_false(vim.t[source_tabnr].tabtype == enums.TabTypeEnum.MAXIMIZE, "source tabtype")
end)

t:test("leaving maximize closes it without stealing the selected tab", function()
  local source_tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  local source_winnr = vim.api.nvim_get_current_win() ---@type integer
  local original_bufnr = vim.api.nvim_win_get_buf(source_winnr) ---@type integer
  local source_bufnr = vim.api.nvim_create_buf(true, true) ---@type integer
  vim.api.nvim_win_set_buf(source_winnr, source_bufnr)

  vim.cmd.tabnew()
  local destination_tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  vim.t[destination_tabnr].tabtype = enums.TabTypeEnum.NORMAL
  vim.api.nvim_set_current_tabpage(source_tabnr)
  register_cleanup(source_tabnr, source_winnr, original_bufnr, { source_bufnr }, { destination_tabnr })

  winnr_command = source_winnr
  Maximize.toggle()
  local normal = maximized.get_normal() ---@type dot.state.maximized.INormalContext|nil
  t.assert_true(normal ~= nil, "normal context")
  ---@cast normal dot.state.maximized.INormalContext

  vim.api.nvim_set_current_tabpage(destination_tabnr)
  t.wait_until(function()
    return not vim.api.nvim_tabpage_is_valid(normal.maximize_tabnr) and maximized.get_normal() == nil
  end, 5000, "maximize tab was not closed")

  t.assert_eq(destination_tabnr, vim.api.nvim_get_current_tabpage(), "selected tab focus")
  t.assert_true(vim.api.nvim_tabpage_is_valid(source_tabnr), "source tab")
  t.assert_false(vim.t[source_tabnr].tabtype == enums.TabTypeEnum.MAXIMIZE, "source tabtype")
end)

t:test("direct maximize tab close clears state without stealing focus", function()
  local source_tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  local source_winnr = vim.api.nvim_get_current_win() ---@type integer
  local original_bufnr = vim.api.nvim_win_get_buf(source_winnr) ---@type integer
  local source_bufnr = vim.api.nvim_create_buf(true, true) ---@type integer
  vim.api.nvim_win_set_buf(source_winnr, source_bufnr)

  vim.cmd.tabnew()
  local destination_tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  vim.t[destination_tabnr].tabtype = enums.TabTypeEnum.NORMAL
  vim.api.nvim_set_current_tabpage(source_tabnr)
  register_cleanup(source_tabnr, source_winnr, original_bufnr, { source_bufnr }, { destination_tabnr })

  winnr_command = source_winnr
  Maximize.toggle()
  local normal = maximized.get_normal() ---@type dot.state.maximized.INormalContext|nil
  t.assert_true(normal ~= nil, "normal context")
  ---@cast normal dot.state.maximized.INormalContext

  vim.api.nvim_set_current_tabpage(destination_tabnr)
  local maximize_tabid = vim.api.nvim_tabpage_get_number(normal.maximize_tabnr) ---@type integer
  vim.api.nvim_cmd({ cmd = "tabclose", args = { tostring(maximize_tabid) } }, {})

  t.assert_false(vim.api.nvim_tabpage_is_valid(normal.maximize_tabnr), "closed maximize tab")
  t.assert_nil(maximized.get_normal(), "cleared normal context")
  t.assert_eq(destination_tabnr, vim.api.nvim_get_current_tabpage(), "selected tab focus")
end)

t:test("explicit close clears state when TabClosed reports an error after closing", function()
  local reports = bootstrap.with_reporter(t)
  local source_tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  local source_winnr = vim.api.nvim_get_current_win() ---@type integer
  local original_bufnr = vim.api.nvim_win_get_buf(source_winnr) ---@type integer
  local source_bufnr = vim.api.nvim_create_buf(true, true) ---@type integer
  register_cleanup(source_tabnr, source_winnr, original_bufnr, { source_bufnr })
  vim.api.nvim_win_set_buf(source_winnr, source_bufnr)

  winnr_command = source_winnr
  Maximize.toggle()
  local normal = maximized.get_normal() ---@type dot.state.maximized.INormalContext|nil
  t.assert_true(normal ~= nil, "normal context")
  ---@cast normal dot.state.maximized.INormalContext

  local error_group = vim.api.nvim_create_augroup("test_maximize_TabClosed_error", { clear = true }) ---@type integer
  t:defer(function()
    pcall(vim.api.nvim_del_augroup_by_id, error_group)
  end)
  vim.api.nvim_create_autocmd("TabClosed", {
    group = error_group,
    callback = function()
      error("injected TabClosed failure")
    end,
  })

  Maximize.toggle()

  t.assert_false(vim.api.nvim_tabpage_is_valid(normal.maximize_tabnr), "closed maximize tab")
  t.assert_nil(maximized.get_normal(), "cleared normal context")
  t.assert_eq(source_tabnr, vim.api.nvim_get_current_tabpage(), "restored source tab")
  t.assert_eq(1, #reports.warn, "reported TabClosed failure")
end)

---@param border                        string
---@return integer
local function open_float(border)
  local tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  local source_winnr = vim.api.nvim_get_current_win() ---@type integer
  local source_bufnr = vim.api.nvim_win_get_buf(source_winnr) ---@type integer
  local bufnr = vim.api.nvim_create_buf(false, true) ---@type integer
  local float_winnr = vim.api.nvim_open_win(bufnr, true, {
    relative = "editor",
    row = 2,
    col = 3,
    width = 20,
    height = 5,
    border = border,
    zindex = 50,
  })
  register_cleanup(tabnr, source_winnr, source_bufnr, { bufnr })
  t:defer(function()
    if vim.api.nvim_win_is_valid(float_winnr) then
      vim.api.nvim_win_close(float_winnr, true)
    end
    maximized.clear_original_float()
  end)
  return float_winnr
end

t:test("float maximize reconfigures and restores the original window", function()
  local tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  local float_winnr = open_float("single")

  local original = vim.api.nvim_win_get_config(float_winnr) ---@type vim.api.keyset.win_config
  winnr_command = float_winnr
  Maximize.toggle()

  local maximized_cfg = vim.api.nvim_win_get_config(float_winnr) ---@type vim.api.keyset.win_config
  t.assert_true(maximized.get_original_float() ~= nil, "float context")
  t.assert_eq(tabnr, vim.api.nvim_get_current_tabpage(), "same tab")
  t.assert_true(maximized_cfg.width > original.width, "maximized width")

  Maximize.toggle()
  local restored = vim.api.nvim_win_get_config(float_winnr) ---@type vim.api.keyset.win_config

  t.assert_nil(maximized.get_original_float(), "cleared float context")
  t.assert_eq(original.relative, restored.relative, "restored relative")
  t.assert_eq(original.width, restored.width, "restored width")
  t.assert_eq(original.height, restored.height, "restored height")
end)

t:test("laying out a maximized float again keeps the border and zindex it restores to", function()
  local float_winnr = open_float("single")
  local single = vim.api.nvim_win_get_config(float_winnr).border
  winnr_command = float_winnr
  Maximize.toggle()

  -- Widgets resize from the config on screen.
  for _ = 1, 3 do
    local wincfg = vim.api.nvim_win_get_config(float_winnr) ---@type vim.api.keyset.win_config
    wincfg.row, wincfg.col, wincfg.width, wincfg.height = 4, 5, 30, 6
    vim.api.nvim_win_set_config(float_winnr, maximized.resolve_resize_config(float_winnr, wincfg).cfg)
  end
  t.assert_eq(51, vim.api.nvim_win_get_config(float_winnr).zindex, "maximized zindex")

  Maximize.toggle()
  local restored = vim.api.nvim_win_get_config(float_winnr) ---@type vim.api.keyset.win_config
  t.assert_same(single, restored.border, "restored border")
  t.assert_eq(50, restored.zindex, "restored zindex")
  t.assert_eq(30, restored.width, "the latest width")
  t.assert_eq(6, restored.height, "the latest height")
end)

t:test("a border set while a float is maximized applies once it is restored", function()
  local double = vim.api.nvim_win_get_config(open_float("double")).border
  local float_winnr = open_float("single")
  winnr_command = float_winnr
  Maximize.toggle()
  local frame = vim.api.nvim_win_get_config(float_winnr).border

  maximized.set_float_config(float_winnr, { border = "double" })
  t.assert_same(frame, vim.api.nvim_win_get_config(float_winnr).border, "the maximized frame stays")
  Maximize.toggle()
  t.assert_same(double, vim.api.nvim_win_get_config(float_winnr).border, "the border set while maximized")
end)

---Splits the current window into two side by side; when the case ends only the right one is left and no window is
---maximized in place.
---@return integer left
---@return integer right
local function side_by_side()
  local right = vim.api.nvim_get_current_win() ---@type integer
  vim.cmd("leftabove vsplit")
  local left = vim.api.nvim_get_current_win() ---@type integer
  vim.api.nvim_win_resize(left, 20, -1)
  t:defer(function()
    local in_place = maximized.get_in_place() ---@type dot.state.maximized.IInPlaceContext|nil
    if in_place ~= nil then
      maximized.dispose_in_place(in_place)
    end
    for _, winnr in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if winnr ~= right then
        vim.api.nvim_win_close(winnr, true)
      end
    end
    winnr_command = 0
  end)
  return left, right
end

t:test("a window type with a handler maximizes through it instead of a transient tab", function()
  local winnr = vim.api.nvim_get_current_win() ---@type integer
  local toggled = {} ---@type integer[]
  Maximize.register("test:owned", {
    toggle = function(target)
      toggled[#toggled + 1] = target
    end,
    is_maximized = function(target)
      return target == winnr
    end,
  })
  vim.w[winnr].wintype = "test:owned"
  t:defer(function()
    vim.w[winnr].wintype = nil
    winnr_command = 0
  end)

  winnr_command = winnr
  Maximize.toggle()

  t.assert_same({ winnr }, toggled)
  t.assert_nil(maximized.get_normal(), "no transient tab")
  t.assert_true(Maximize.is_maximized(winnr), "the handler answers")
end)

t:test("in-place maximize restores the layout on the next toggle or once another window takes the focus", function()
  local tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  local left, right = side_by_side()
  local layout = vim.fn.winrestcmd() ---@type string

  Maximize.in_place.toggle(left)
  t.assert_eq(tabnr, vim.api.nvim_get_current_tabpage(), "same tab")
  t.assert_true(vim.api.nvim_win_get_width(left) > 20, "enlarged")
  t.assert_true(Maximize.in_place.is_maximized(left))
  Maximize.in_place.toggle(left)
  t.assert_false(Maximize.in_place.is_maximized(left))
  t.assert_eq(layout, vim.fn.winrestcmd(), "restored by the toggle")

  Maximize.in_place.toggle(left)
  local float = vim.api.nvim_open_win(t:buffer(), true, {
    relative = "editor",
    row = 0,
    col = 0,
    width = 5,
    height = 1,
  })
  vim.api.nvim_win_close(float, true)
  t.assert_true(Maximize.in_place.is_maximized(left), "a float keeps it maximized")
  vim.api.nvim_set_current_win(right)
  t.assert_false(Maximize.in_place.is_maximized(left))
  t.assert_eq(layout, vim.fn.winrestcmd(), "restored once another window takes the focus")
end)

t:test("in-place maximize restores the sizes on leaving the tab", function()
  local left, right = side_by_side()
  local width = vim.api.nvim_win_get_width(right) ---@type integer
  local tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  Maximize.in_place.toggle(left)
  vim.cmd("tabnew")
  local added = vim.api.nvim_get_current_tabpage() ---@type integer
  t:defer(function()
    close_tab(added)
  end)
  t.assert_false(Maximize.in_place.is_maximized(left), "leaving the tab restores it")
  vim.api.nvim_set_current_tabpage(tabnr)
  -- The tabline the new tab brings takes a row; the widths are the layout's.
  t.assert_eq(20, vim.api.nvim_win_get_width(left))
  t.assert_eq(width, vim.api.nvim_win_get_width(right))
end)

t:test("in-place maximize restores the sizes whatever floats open or close meanwhile", function()
  local left, right = side_by_side()
  vim.api.nvim_set_current_win(right)
  vim.cmd("leftabove vsplit")
  local middle = vim.api.nvim_get_current_win() ---@type integer
  vim.api.nvim_win_resize(middle, 20, -1)
  local float =
    vim.api.nvim_open_win(t:buffer(), false, { relative = "editor", row = 0, col = 0, width = 5, height = 1 })

  Maximize.in_place.toggle(left)
  vim.api.nvim_win_close(float, true)
  Maximize.in_place.toggle(left)
  t.assert_same(
    { 20, 20, vim.o.columns - 42 },
    { vim.api.nvim_win_get_width(left), vim.api.nvim_win_get_width(middle), vim.api.nvim_win_get_width(right) }
  )
end)

t:test("closing an in-place maximized window gives the others their sizes back", function()
  local left, right = side_by_side()
  vim.api.nvim_set_current_win(right)
  vim.cmd("aboveleft split")
  local top = vim.api.nvim_get_current_win() ---@type integer
  local cmdheight = vim.o.cmdheight ---@type integer
  t:defer(function()
    vim.o.cmdheight = cmdheight
  end)
  Maximize.in_place.toggle(top)

  vim.api.nvim_win_close(top, true)
  t.assert_false(Maximize.is_maximized(top))
  t.wait_until(function()
    return vim.api.nvim_win_get_width(left) == 20
  end, 1000, "the window beside it back to its width")
  t.assert_eq(cmdheight, vim.o.cmdheight, "the command line keeps its height")
end)

t:test("in-place maximize restores no height of a window left alone in its column", function()
  local left, right = side_by_side()
  vim.cmd("wincmd l | belowright split")
  local bottom = vim.api.nvim_get_current_win() ---@type integer
  vim.api.nvim_set_current_win(right)
  local cmdheight = vim.o.cmdheight ---@type integer
  t:defer(function()
    vim.o.cmdheight = cmdheight
  end)
  Maximize.in_place.toggle(right)
  vim.api.nvim_win_close(bottom, true)

  Maximize.in_place.toggle(right)
  t.assert_eq(20, vim.api.nvim_win_get_width(left))
  t.assert_eq(cmdheight, vim.o.cmdheight, "the command line keeps its height")
  t.assert_eq(vim.api.nvim_win_get_height(left), vim.api.nvim_win_get_height(right), "the column's full height")
end)

t:test("restore ends the maximize of a window by its handler, and leaves other windows as they are", function()
  local left, right = side_by_side()
  Maximize.register("test:in-place", Maximize.in_place)
  vim.w[left].wintype = "test:in-place"
  Maximize.in_place.toggle(left)

  Maximize.restore(right)
  t.assert_true(Maximize.is_maximized(left), "restoring another window")
  Maximize.restore(left)
  t.assert_false(Maximize.is_maximized(left))
  t.assert_eq(20, vim.api.nvim_win_get_width(left))
  Maximize.restore(left)
  t.assert_false(Maximize.is_maximized(left), "restoring it again does not maximize it")
end)

t:run()

local __module_name__ = "era.dressing.treesitter_context" ---@type string

local layout = require("era.dressing.treesitter_context.layout")
local query = require("era.dressing.treesitter_context.query")
local render = require("era.dressing.treesitter_context.render")

-- The values nvim-treesitter-context ran with: min_window_height, max_lines = "20%".
local MIN_WINDOW_HEIGHT = 30 ---@type integer
local MAX_HEIGHT_RATIO = 0.2 ---@type number

local LEFT_MOUSE = vim.keycode("<LeftMouse>") ---@type string
local ON_KEY_NAMESPACE = vim.api.nvim_create_namespace(__module_name__) ---@type integer
local REDRAW_NAMESPACE = vim.api.nvim_create_namespace(__module_name__ .. ".redraw") ---@type integer

-- Options that change the gutter, the screen rows, what a context row shows, or eligibility.
---@type string[]
local OPTION_PATTERNS = {
  "bufhidden",
  "conceallevel",
  "foldcolumn",
  "list",
  "listchars",
  "number",
  "numberwidth",
  "relativenumber",
  "signcolumn",
  "spell",
  "statuscolumn",
  "wrap",
}

---@class era.dressing.treesitter_context
local M = {}

local initialized = false ---@type boolean
local enabled = false ---@type boolean
local reported = false ---@type boolean
local views = {} ---@type table<integer, string>
local cursor_lnums = {} ---@type table<integer, integer>
local layouts = {} ---@type table<integer, string>
local updated = {} ---@type table<integer, true>
local forced = {} ---@type table<integer, true>
local gutter_pending = {} ---@type table<integer, true>

---@param winnr                         integer
---@return boolean
local function is_eligible(winnr)
  if not dot.win.is_sourcefile(winnr) or vim.api.nvim_get_option_value("previewwindow", { win = winnr }) then
    return false
  end
  if vim.api.nvim_win_get_height(winnr) < MIN_WINDOW_HEIGHT then
    return false
  end
  local bufnr = vim.api.nvim_win_get_buf(winnr) ---@type integer
  -- A float showing the buffer counts as a window of it, so leaving a changed buffer would skip E37, and closing the
  -- float later would then unload or wipe it with its changes.
  if render.unloads_when_hidden(bufnr) then
    return false
  end
  return vim.treesitter.highlighter.active[bufnr] ~= nil
end

-- The screen row, from the first text row, of the first character of `row`, which is not above the topline, or nil when
-- smoothscroll has scrolled the topline's first character out of view. Unlike screenpos(), it does not read the
-- window's botline, which a jump has not updated yet when CursorMoved runs.
---@param winnr                         integer
---@param view                          vim.fn.winsaveview.ret
---@param row                           integer
---@return integer|nil
local function screen_row(winnr, view, row)
  if row == view.topline - 1 then
    return view.skipcol == 0 and view.topfill or nil
  end
  local height = vim.api.nvim_win_text_height(winnr, {
    start_row = view.topline - 1,
    start_vcol = view.skipcol,
    end_row = row,
    end_vcol = 0,
  })
  return view.topfill + height.all
end

-- The window's own gutter for each row, evaluated for the window: its signs, folds and numbers, with relativenumber
-- counted from its cursor over closed folds.
---@param winnr                         integer
---@param rows                          integer[]
---@param textoff                       integer
---@return era.dressing.treesitter_context.render.IGutter
local function gutter(winnr, rows, textoff)
  local expr = vim.api.nvim_get_option_value("statuscolumn", { win = winnr }) ---@type string
  ---@type era.dressing.treesitter_context.render.IGutter
  local result = { lines = {}, highlights = {} }
  for index, row in ipairs(rows) do
    local line = "" ---@type string
    if expr ~= "" then
      local ok, data = pcall(vim.api.nvim_eval_statusline, expr, {
        winid = winnr,
        use_statuscol_lnum = row + 1,
        highlights = true,
        fillchar = " ",
        maxwidth = textoff,
      })
      if ok then
        line = data.str
        local highlights = data.highlights ---@type vim.api.keyset.eval_statusline_ret.highlight[]
        for at, hl in ipairs(highlights) do
          local end_col = at < #highlights and highlights[at + 1].start or #line ---@type integer
          if end_col > hl.start then
            local groups = {} ---@type string[]
            for _, group in ipairs(hl.groups) do
              groups[#groups + 1] = group:find("LineNr", 1, true) and "TreesitterContextLineNumber" or group
            end
            result.highlights[#result.highlights + 1] =
              { row = index - 1, start_col = hl.start, end_col = end_col, groups = groups }
          end
        end
      end
    end
    result.lines[index] = line
  end
  return result
end

-- Signs that decoration providers place while drawing the context rows, and the statuscolumn's cache, which a redraw
-- clears when it starts, settle only after the redraw: the gutter is evaluated again once a redraw ends.
---@param winnr                         integer
---@return nil
local function schedule_gutter(winnr)
  gutter_pending[winnr] = true
end

---@return nil
local function flush_gutters()
  local winnrs = gutter_pending ---@type table<integer, true>
  gutter_pending = {}
  for winnr in pairs(winnrs) do
    if enabled and vim.api.nvim_win_is_valid(winnr) then
      local rows = render.rows(winnr) ---@type integer[]
      if #rows > 0 then
        local textoff = vim.fn.getwininfo(winnr)[1].textoff ---@type integer
        render.set_gutter(winnr, gutter(winnr, rows, textoff))
      end
    end
  end
end

---@class era.dressing.treesitter_context.IMeasure
---@field public view                   vim.fn.winsaveview.ret
---@field public info                   vim.fn.getwininfo.ret.item
---@field public height                 integer
---@field public cursor_srow            integer
---@field public layout                 string What the rows shown depend on, besides the text and the cursor column.

---@param winnr                         integer
---@return era.dressing.treesitter_context.IMeasure
local function measure(winnr)
  local view = vim.api.nvim_win_call(winnr, vim.fn.winsaveview) ---@type vim.fn.winsaveview.ret
  local info = vim.fn.getwininfo(winnr)[1] ---@type vim.fn.getwininfo.ret.item
  local height = vim.api.nvim_win_get_height(winnr) ---@type integer
  -- A cursor on a topline scrolled past its first character leaves no room.
  local cursor_srow = view.lnum >= view.topline and screen_row(winnr, view, view.lnum - 1) or 0 ---@type integer
  ---@type string
  local layout_key = table.concat({
    vim.api.nvim_win_get_buf(winnr),
    view.topline,
    view.topfill,
    view.skipcol,
    view.leftcol,
    view.lnum,
    cursor_srow,
    height,
    info.width,
    info.textoff,
  }, ":")
  return { view = view, info = info, height = height, cursor_srow = cursor_srow, layout = layout_key }
end

local update ---@type fun(winnr: integer, force?: boolean): nil

---@param bufnr                         integer
---@param force                         ?boolean
---@return nil
local function update_buffer(bufnr, force)
  for _, winnr in ipairs(vim.fn.win_findbuf(bufnr)) do
    update(winnr, force)
  end
end

---@param winnr                         integer
---@param force                         ?boolean
---@return nil
local function refresh(winnr, force)
  if render.is_float(winnr) or vim.api.nvim_win_get_tabpage(winnr) ~= vim.api.nvim_get_current_tabpage() then
    return
  end
  local bufnr = vim.api.nvim_win_get_buf(winnr) ---@type integer
  -- Hidden floats still show the buffer, so an ineligible window closes them.
  if not is_eligible(winnr) then
    views[winnr] = nil
    layouts[winnr] = nil
    render.close(winnr)
    return
  end

  local measured = measure(winnr) ---@type era.dressing.treesitter_context.IMeasure
  local view, info, height = measured.view, measured.info, measured.height
  local cursor_srow = measured.cursor_srow ---@type integer
  local key = measured.layout .. ":" .. vim.api.nvim_buf_get_changedtick(bufnr) .. ":" .. view.col ---@type string
  cursor_lnums[winnr] = view.lnum
  layouts[winnr] = measured.layout
  if not force and views[winnr] == key then
    return
  end
  views[winnr] = key
  updated[winnr] = true

  local max_height = math.min(math.ceil(height * MAX_HEIGHT_RATIO), cursor_srow) ---@type integer
  local rows = {} ---@type integer[]
  if max_height > 0 then
    local candidates = query.candidates(bufnr, view.lnum - 1, view.col, function()
      update_buffer(bufnr, true)
    end)
    for _, candidate in ipairs(candidates) do
      -- A first row above the topline, or one scrolled past its first character, is hidden.
      if candidate.first + 1 >= view.topline then
        candidate.srow = screen_row(winnr, view, candidate.first)
      end
    end
    rows = layout.select(candidates, max_height)
  end

  render.show(winnr, bufnr, rows, {
    textoff = info.textoff,
    width = info.width,
    leftcol = view.leftcol,
    gutter = #rows > 0 and info.textoff > 0 and gutter(winnr, rows, info.textoff) or nil,
  })
  if #rows > 0 and info.textoff > 0 then
    schedule_gutter(winnr)
  end
end

-- A failure would repeat on every cursor move, so it is reported once and the window's context closes.
---@param winnr                         integer
---@param force                         ?boolean
---@return nil
update = function(winnr, force)
  if not enabled or vim.fn.getcmdtype() ~= "" or not vim.api.nvim_win_is_valid(winnr) then
    return
  end
  local ok, err = xpcall(refresh, debug.traceback, winnr, force)
  if not ok then
    views[winnr] = nil
    render.close(winnr)
    if not reported then
      reported = true
      stl.reporter.error({
        from = __module_name__,
        subject = "update",
        message = "Failed to update the context of a window",
        details = { winnr = winnr, error = err },
      })
    end
  end
end

---@param force                         ?boolean
---@return nil
local function update_tab(force)
  for _, winnr in ipairs(vim.api.nvim_tabpage_list_wins(vim.api.nvim_get_current_tabpage())) do
    update(winnr, force)
  end
end

-- A click on a context row would move the cursor to the row the float covers; it goes to the row shown instead.
---@param key                           string
---@return string|nil
local function on_key(key)
  if key ~= LEFT_MOUSE or vim.api.nvim_get_mode().mode ~= "n" then
    return nil
  end
  local position = vim.fn.getmousepos()
  local winnr = position.winid ---@type integer
  local rows = render.rows(winnr) ---@type integer[]
  if #rows == 0 then
    return nil
  end
  local info = vim.fn.getwininfo(winnr)[1] ---@type vim.fn.getwininfo.ret.item
  -- The separator to the right of the window reports the window as well, one column past its width.
  if position.wincol < 1 or position.wincol > info.width then
    return nil
  end
  local index = position.screenrow - info.winrow - info.winbar ---@type integer
  local row = index >= 0 and rows[index + 1] or nil ---@type integer|nil
  if row == nil then
    return nil
  end
  vim.api.nvim_set_current_win(winnr)
  vim.cmd("normal! m'")
  vim.api.nvim_win_set_cursor(winnr, { row + 1, 0 })
  return ""
end

---@return nil
local function enable()
  local augroup = stl.nvim.fn.augroup(__module_name__) ---@type integer

  vim.api.nvim_create_autocmd({ "CursorMoved", "WinEnter" }, {
    group = augroup,
    callback = function()
      update(vim.api.nvim_get_current_win())
    end,
  })
  -- Typing moves the cursor on every key; the context follows a change of line only.
  vim.api.nvim_create_autocmd("CursorMovedI", {
    group = augroup,
    callback = function()
      local winnr = vim.api.nvim_get_current_win() ---@type integer
      if vim.api.nvim_win_get_cursor(winnr)[1] ~= cursor_lnums[winnr] then
        update(winnr)
      end
    end,
  })
  vim.api.nvim_create_autocmd("TextChanged", {
    group = augroup,
    callback = function(event)
      update_buffer(event.buf)
    end,
  })
  vim.api.nvim_create_autocmd("WinScrolled", {
    group = augroup,
    callback = function()
      for key in pairs(vim.v.event) do
        local winnr = tonumber(key) ---@type integer|nil
        if winnr ~= nil then
          update(winnr)
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd("WinResized", {
    group = augroup,
    callback = function()
      for _, winnr in ipairs(vim.v.event.windows) do
        update(winnr)
      end
    end,
  })
  -- The floats of the previous buffer close now; nvim-treesitter starts the highlighter in handlers of the same events.
  vim.api.nvim_create_autocmd({ "BufWinEnter", "FileType" }, {
    group = augroup,
    callback = function(event)
      update_buffer(event.buf)
      vim.schedule(function()
        update_buffer(event.buf, true)
      end)
    end,
  })
  vim.api.nvim_create_autocmd({ "VimResized", "TabEnter" }, {
    group = augroup,
    callback = function()
      update_tab()
    end,
  })
  -- Diffview sets several options on each pane at once; they are taken together before the redraw.
  vim.api.nvim_create_autocmd("OptionSet", {
    group = augroup,
    pattern = OPTION_PATTERNS,
    callback = function()
      for _, winnr in ipairs(vim.api.nvim_tabpage_list_wins(vim.api.nvim_get_current_tabpage())) do
        forced[winnr] = true
      end
    end,
  })
  vim.api.nvim_create_autocmd("DiagnosticChanged", {
    group = augroup,
    callback = function(event)
      for _, winnr in ipairs(vim.fn.win_findbuf(event.buf)) do
        if #render.rows(winnr) > 0 then
          schedule_gutter(winnr)
        end
      end
    end,
  })
  -- The command line is still active while CmdlineLeave runs.
  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = augroup,
    callback = function()
      vim.schedule(function()
        update(vim.api.nvim_get_current_win())
      end)
    end,
  })
  -- The scroll animation restores its start view in a handler of its own, which no WinScrolled reports.
  vim.api.nvim_create_autocmd("User", {
    group = augroup,
    pattern = "EraScrollRestore",
    callback = function(event)
      update(event.data.winnr)
    end,
  })
  -- A handler after this module's may move a view again, which no further WinScrolled reports, and folds open or close
  -- with no event at all; SafeState comes before the redraw. Only the layout is compared there: typed text and the
  -- cursor column change on every key in Insert mode.
  vim.api.nvim_create_autocmd("SafeState", {
    group = augroup,
    callback = function()
      -- `:noautocmd close`, or a close inside another autocmd, runs no WinClosed for the window.
      render.collect()
      local winnrs = forced ---@type table<integer, true>
      forced = {}
      for winnr in pairs(winnrs) do
        update(winnr, true)
      end
      winnrs = updated
      updated = {}
      winnrs[vim.api.nvim_get_current_win()] = true
      for winnr in pairs(winnrs) do
        if layouts[winnr] ~= nil and vim.api.nvim_win_is_valid(winnr) and measure(winnr).layout ~= layouts[winnr] then
          update(winnr)
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = augroup,
    callback = function(event)
      local winnr = tonumber(event.match) ---@type integer|nil
      if winnr == nil then
        return
      end
      if render.is_float(winnr) then
        render.forget(winnr)
        return
      end
      views[winnr] = nil
      layouts[winnr] = nil
      cursor_lnums[winnr] = nil
      updated[winnr] = nil
      forced[winnr] = nil
      render.close(winnr)
      render.collect()
    end,
  })

  vim.on_key(on_key, ON_KEY_NAMESPACE)
  update_tab(true)
end

---@return nil
local function disable()
  stl.nvim.fn.augroup(__module_name__)
  vim.on_key(nil, ON_KEY_NAMESPACE)
  render.close_all()
  views = {}
  layouts = {}
  cursor_lnums = {}
  updated = {}
  forced = {}
end

--- Follow the toggle; the context shows in each eligible window of the current tab.
---@return nil
function M.dressing()
  if initialized then
    return
  end
  initialized = true

  -- A callback scheduled from a timer or another scheduled callback may still run before the redraw.
  vim.api.nvim_set_decoration_provider(REDRAW_NAMESPACE, {
    on_end = function()
      if next(gutter_pending) ~= nil then
        vim.schedule(flush_gutters)
      end
    end,
  })

  stl.fn.observe({ dot.context.plugin.treesitter_context }, function()
    local flag = dot.context.plugin.treesitter_context:snapshot() == true ---@type boolean
    if flag == enabled then
      return
    end
    enabled = flag
    if flag then
      enable()
    else
      disable()
    end
  end, false)
end

return M

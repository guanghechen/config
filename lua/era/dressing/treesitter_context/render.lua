local __module_name__ = "era.dressing.treesitter_context.render" ---@type string

local NAMESPACE = vim.api.nvim_create_namespace(__module_name__) ---@type integer

---@param group                         string
---@return string
local function winhighlight(group)
  return ("Normal:%s,NormalNC:%s,NormalFloat:%s"):format(group, group, group)
end

local WINHL_TEXT = winhighlight("TreesitterContext") ---@type string
local WINHL_BOTTOM = winhighlight("TreesitterContextBottom") ---@type string
local WINHL_GUTTER = winhighlight("TreesitterContextLineNumber") ---@type string

-- A new float copies the options of the current window, and style=minimal leaves diff, scrollbind, cursorbind and
-- foldmethod as they were; WinScrolled and WinResized of the floats would reach every handler, such as scroll's.
local FLOAT_OPTIONS = {
  "eventignorewin=WinScrolled,WinResized",
  "winpinned",
  "winfixbuf",
  "nodiff",
  "noscrollbind",
  "nocursorbind",
  "nofoldenable",
  "foldmethod=manual",
  "nowrap",
  "nosmoothscroll",
  "scrolloff=0",
  "sidescrolloff=0",
  "nonumber",
  "norelativenumber",
  "signcolumn=no",
  "foldcolumn=0",
  "statuscolumn=",
  "nocursorline",
  "nocursorcolumn",
  "colorcolumn=",
  "winblend=0",
} ---@type string[]

-- The options a context float takes from its source window.
local FOLLOWED_OPTIONS = { "conceallevel", "list", "listchars", "spell" } ---@type string[]

---@class era.dressing.treesitter_context.render.IFloat
---@field public winnr                  integer
---@field public config                 string|nil The geometry it shows at, nil while hidden.
---@field public view                   string|nil
---@field public winhighlight           string|nil
---@field public followed               string|nil

---@class era.dressing.treesitter_context.render.IState
---@field public bufnr                  integer
---@field public rows                   integer[]
---@field public floats                 era.dressing.treesitter_context.render.IFloat[]
---@field public gutter                 era.dressing.treesitter_context.render.IFloat|nil
---@field public gutter_bufnr           integer|nil
---@field public gutter_content         string|nil

---@class era.dressing.treesitter_context.render.IGutter
---@field public lines                  string[]
---@field public highlights             { row: integer, start_col: integer, end_col: integer, groups: string[] }[]

---@class era.dressing.treesitter_context.render.IView
---@field public textoff                integer
---@field public width                  integer
---@field public leftcol                integer
---@field public gutter                 era.dressing.treesitter_context.render.IGutter|nil

---@class era.dressing.treesitter_context.render
local M = {}

-- The 'bufhidden' values that unload a buffer once no window shows it.
---@type table<string, true>
local UNLOADED_WHEN_HIDDEN = { delete = true, unload = true, wipe = true }

local states = {} ---@type table<integer, era.dressing.treesitter_context.render.IState>
local owners = {} ---@type table<integer, integer>
-- Floats kept, hidden, as the last window of a changed buffer that unloads once hidden.
local kept = {} ---@type table<integer, true>

---@param value                         string
---@return string
local function escape(value)
  return (value:gsub('[\\ |"]', "\\%0"))
end

-- `:noautocmd setlocal` in the window: OptionSet would run every handler in the float, as if it were current.
---@param winnr                         integer
---@param args                          string[]
---@return nil
local function setlocal(winnr, args)
  vim.api.nvim_win_call(winnr, function()
    vim.cmd({ cmd = "setlocal", args = args, mods = { noautocmd = true } })
  end)
end

---@param source_winnr                  integer
---@param bufnr                         integer
---@param extra                         string[]
---@return integer
local function open(source_winnr, bufnr, extra)
  local winnr = vim.api.nvim_open_win(bufnr, false, {
    relative = "win",
    win = source_winnr,
    row = 0,
    col = 0,
    width = 1,
    height = 1,
    focusable = false,
    style = "minimal",
    border = "none",
    hide = true,
    noautocmd = true,
    zindex = dot.var.zindex.TREESITTER_CONTEXT,
  })
  vim.w[winnr].wintype = stl.e.WinTypeEnum.TREESITTER_CONTEXT
  vim.w[winnr][dot.var.N_WINLINE_DISABLED] = true
  setlocal(winnr, vim.list_extend(vim.list_extend({}, FLOAT_OPTIONS), extra))
  owners[winnr] = source_winnr
  return winnr
end

---@param float                         era.dressing.treesitter_context.render.IFloat
---@return nil
local function hide(float)
  if float.config ~= nil and vim.api.nvim_win_is_valid(float.winnr) then
    vim.api.nvim_win_set_config(float.winnr, { hide = true })
  end
  float.config = nil
end

---@param float                         era.dressing.treesitter_context.render.IFloat
---@param source_winnr                  integer
---@param row                           integer
---@param col                           integer
---@param width                         integer
---@param height                        integer
---@return nil
local function place(float, source_winnr, row, col, width, height)
  local config = table.concat({ row, col, width, height }, ":") ---@type string
  if float.config == config then
    return
  end
  vim.api.nvim_win_set_config(float.winnr, {
    relative = "win",
    win = source_winnr,
    row = row,
    col = col,
    width = math.max(width, 1),
    height = height,
    hide = false,
  })
  float.config = config
end

-- A float that is the last window of a changed buffer, which unloads once hidden, holds the changes: closing it would
-- unload the buffer with them, or with 'confirm' ask whether to. A window can leave such a buffer without E37 while the
-- floats show it, as when `noautocmd setlocal bufhidden=wipe` runs before the window leaves.
---@param winnr                         integer
---@return boolean
local function holds_changes(winnr)
  local bufnr = vim.api.nvim_win_get_buf(winnr) ---@type integer
  return vim.api.nvim_get_option_value("modified", { buf = bufnr })
    and M.unloads_when_hidden(bufnr)
    and #vim.fn.win_findbuf(bufnr) == 1
end

-- A kept float is hidden, yet like any window it keeps its tab from closing until the changes are saved; the report
-- tells which buffer holds it.
---@param winnr                         integer
---@return nil
local function close_float(winnr)
  if vim.api.nvim_win_is_valid(winnr) and holds_changes(winnr) then
    if not kept[winnr] then
      local bufnr = vim.api.nvim_win_get_buf(winnr) ---@type integer
      stl.reporter.warn({
        from = __module_name__,
        subject = "close_float",
        message = ("Kept a hidden context window holding the unsaved changes of buffer %d"):format(bufnr),
        details = { winnr = winnr, bufnr = bufnr, name = vim.api.nvim_buf_get_name(bufnr) },
      })
    end
    kept[winnr] = true
    return
  end
  if vim.api.nvim_win_is_valid(winnr) then
    pcall(vim.api.nvim_win_close, winnr, false)
  end
  kept[winnr] = nil
  owners[winnr] = nil
end

-- Closing a window inside an autocmd keeps its WinClosed from running, so per-window state elsewhere, such as
-- indentline's, would never be dropped; the floats hide now and close on the next tick. The close is not forced.
---@param state                         era.dressing.treesitter_context.render.IState
---@return nil
local function dispose(state)
  local winnrs = {} ---@type integer[]
  for _, float in ipairs(state.floats) do
    hide(float)
    winnrs[#winnrs + 1] = float.winnr
  end
  if state.gutter ~= nil then
    hide(state.gutter)
    winnrs[#winnrs + 1] = state.gutter.winnr
  end
  local gutter_bufnr = state.gutter_bufnr ---@type integer|nil
  vim.schedule(function()
    for _, winnr in ipairs(winnrs) do
      close_float(winnr)
    end
    if gutter_bufnr ~= nil and vim.api.nvim_buf_is_valid(gutter_bufnr) then
      vim.api.nvim_buf_delete(gutter_bufnr, { force = true })
    end
  end)
end

---@param state                         era.dressing.treesitter_context.render.IState
---@param gutter                        era.dressing.treesitter_context.render.IGutter
---@return nil
local function write_gutter(state, gutter)
  local parts = { table.concat(gutter.lines, "\n") } ---@type string[]
  for _, hl in ipairs(gutter.highlights) do
    parts[#parts + 1] = table.concat({ hl.row, hl.start_col, hl.end_col, table.concat(hl.groups, ",") }, ":")
  end
  local content = table.concat(parts, "\n") ---@type string
  if state.gutter_content == content then
    return
  end
  local bufnr = state.gutter_bufnr --[[@as integer]]
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, gutter.lines)
  vim.api.nvim_buf_clear_namespace(bufnr, NAMESPACE, 0, -1)
  for _, hl in ipairs(gutter.highlights) do
    vim.api.nvim_buf_set_extmark(bufnr, NAMESPACE, hl.row, hl.start_col, { end_col = hl.end_col, hl_group = hl.groups })
  end
  vim.api.nvim_buf_set_extmark(bufnr, NAMESPACE, #gutter.lines - 1, 0, {
    end_row = #gutter.lines,
    hl_group = "TreesitterContextLineNumberBottom",
    hl_eol = true,
  })
  state.gutter_content = content
end

---@param source_winnr                  integer
---@param state                         era.dressing.treesitter_context.render.IState
---@param rows                          integer[]
---@param gutter                        era.dressing.treesitter_context.render.IGutter
---@param textoff                       integer
---@return nil
local function show_gutter(source_winnr, state, rows, gutter, textoff)
  -- Wiping the buffer closes its float too.
  if state.gutter_bufnr == nil or not vim.api.nvim_buf_is_valid(state.gutter_bufnr) then
    state.gutter_bufnr = vim.api.nvim_create_buf(false, true)
    state.gutter_content = nil
    state.gutter = nil
  end
  if state.gutter == nil or not vim.api.nvim_win_is_valid(state.gutter.winnr) then
    local winnr = open(source_winnr, state.gutter_bufnr, {
      "winhighlight=" .. WINHL_GUTTER,
      "nolist",
      "nospell",
      "conceallevel=0",
      "undolevels=-1",
    })
    state.gutter = { winnr = winnr }
  end
  write_gutter(state, gutter)
  place(state.gutter, source_winnr, 0, 0, textoff, #rows)
end

---Shows `rows` of the window's buffer at its top, one float a row, and the window's gutter for them beside.
---@param source_winnr                  integer
---@param bufnr                         integer
---@param rows                          integer[]
---@param view                          era.dressing.treesitter_context.render.IView
---@return nil
function M.show(source_winnr, bufnr, rows, view)
  local state = states[source_winnr] ---@type era.dressing.treesitter_context.render.IState|nil
  if state ~= nil and state.bufnr ~= bufnr then
    M.close(source_winnr)
    state = nil
  end
  if #rows == 0 then
    M.hide(source_winnr)
    return
  end
  if state == nil then
    state = { bufnr = bufnr, rows = {}, floats = {} }
    states[source_winnr] = state
  end

  local followed = {} ---@type string[]
  for _, name in ipairs(FOLLOWED_OPTIONS) do
    local value = vim.api.nvim_get_option_value(name, { win = source_winnr }) ---@type any
    if type(value) == "boolean" then
      followed[#followed + 1] = value and name or ("no" .. name)
    else
      followed[#followed + 1] = name .. "=" .. escape(tostring(value))
    end
  end
  local followed_key = table.concat(followed, " ") ---@type string
  -- An edit above a float's row moves its topline along with the text.
  local changedtick = vim.api.nvim_buf_get_changedtick(bufnr) ---@type integer

  for index, row in ipairs(rows) do
    local float = state.floats[index] ---@type era.dressing.treesitter_context.render.IFloat|nil
    if float == nil or not vim.api.nvim_win_is_valid(float.winnr) then
      float = { winnr = open(source_winnr, bufnr, {}) }
      state.floats[index] = float
    end
    if float.followed ~= followed_key then
      setlocal(float.winnr, followed)
      float.followed = followed_key
    end
    local winhl = index == #rows and WINHL_BOTTOM or WINHL_TEXT ---@type string
    if float.winhighlight ~= winhl then
      setlocal(float.winnr, { "winhighlight=" .. winhl })
      float.winhighlight = winhl
    end
    place(float, source_winnr, index - 1, view.textoff, view.width - view.textoff, 1)
    local float_view = row .. ":" .. view.leftcol .. ":" .. changedtick ---@type string
    if float.view ~= float_view then
      vim.api.nvim_win_call(float.winnr, function()
        vim.fn.winrestview({
          topline = row + 1,
          lnum = row + 1,
          col = 0,
          leftcol = view.leftcol,
          topfill = 0,
          skipcol = 0,
        })
      end)
      float.view = float_view
    end
  end
  for index = #rows + 1, #state.floats do
    hide(state.floats[index])
  end

  if view.gutter ~= nil and view.textoff > 0 then
    show_gutter(source_winnr, state, rows, view.gutter, view.textoff)
  elseif state.gutter ~= nil then
    hide(state.gutter)
  end
  state.rows = rows
end

---Rewrites the gutter of the rows shown, when its content changed.
---@param source_winnr                  integer
---@param gutter                        era.dressing.treesitter_context.render.IGutter
---@return nil
function M.set_gutter(source_winnr, gutter)
  local state = states[source_winnr] ---@type era.dressing.treesitter_context.render.IState|nil
  if state == nil or #state.rows == 0 or state.gutter == nil or state.gutter.config == nil then
    return
  end
  if state.gutter_bufnr ~= nil and vim.api.nvim_buf_is_valid(state.gutter_bufnr) then
    write_gutter(state, gutter)
  end
end

---Hides the window's context and keeps its floats for the next rows.
---@param source_winnr                  integer
---@return nil
function M.hide(source_winnr)
  local state = states[source_winnr] ---@type era.dressing.treesitter_context.render.IState|nil
  if state == nil then
    return
  end
  for _, float in ipairs(state.floats) do
    hide(float)
  end
  if state.gutter ~= nil then
    hide(state.gutter)
  end
  state.rows = {}
end

---@param source_winnr                  integer
---@return nil
function M.close(source_winnr)
  local state = states[source_winnr] ---@type era.dressing.treesitter_context.render.IState|nil
  if state == nil then
    return
  end
  states[source_winnr] = nil
  dispose(state)
end

---@return nil
function M.close_all()
  for source_winnr in pairs(states) do
    M.close(source_winnr)
  end
end

---Drops a float that closed on its own, such as with its tab.
---@param winnr                         integer
---@return nil
function M.forget(winnr)
  local source_winnr = owners[winnr] ---@type integer|nil
  owners[winnr] = nil
  kept[winnr] = nil
  local state = source_winnr and states[source_winnr] ---@type era.dressing.treesitter_context.render.IState|nil
  if state == nil then
    return
  end
  for _, float in ipairs(state.floats) do
    if float.winnr == winnr then
      float.config = nil
    end
  end
end

---@param winnr                         integer
---@return boolean
function M.is_float(winnr)
  return owners[winnr] ~= nil
end

---Closes the floats of windows that closed without WinClosed, as `:noautocmd close` does, and the floats kept for
---changes that are saved or shown elsewhere by now.
---@return nil
function M.collect()
  for source_winnr in pairs(states) do
    if not vim.api.nvim_win_is_valid(source_winnr) then
      M.close(source_winnr)
    end
  end
  for winnr in pairs(kept) do
    close_float(winnr)
  end
end

---@param bufnr                         integer
---@return boolean
function M.unloads_when_hidden(bufnr)
  return UNLOADED_WHEN_HIDDEN[vim.api.nvim_get_option_value("bufhidden", { buf = bufnr })] == true
end

---@param source_winnr                  integer
---@return integer[]
function M.rows(source_winnr)
  local state = states[source_winnr] ---@type era.dressing.treesitter_context.render.IState|nil
  return state and state.rows or {}
end

return M

---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.m.diffview.view.workspace.view" ---@type string

local config = require("era.m.diffview.config")
local layout_util = require("era.m.diffview.layout")
local pane_changes = require("era.m.diffview.pane.changes")
local pane_commits = require("era.m.diffview.pane.commits")
local pane_sbs = require("era.m.diffview.pane.sbs")

local HISTORY_HEIGHT = 2 ---@type integer (one winline row plus one content row)
---@type era.m.diffview.view.workspace.SidebarPane[]
local SIDEBAR_PANES = { "staged", "unstaged", "history" }

---Workspace view controller.
---Manages Changes, History, shared preview, and workspace lifecycle.
---@class era.m.diffview.view.workspace.view
local M = {}

----------------------------------------------------------------------------------------------------
-- Type definitions
----------------------------------------------------------------------------------------------------

---@class era.m.diffview.view.workspace.IChangesPane
---@field public stage_type              stl.m.diffview.StageTypeEnum
---@field public winnr                   integer|nil
---@field public bufnr                   integer|nil

---@class era.m.diffview.view.workspace.IChangesLayout
---@field public staged                  era.m.diffview.view.workspace.IChangesPane
---@field public unstaged                era.m.diffview.view.workspace.IChangesPane
---@field public last_focused_stage_type stl.m.diffview.StageTypeEnum

---@class era.m.diffview.view.workspace.ILayout
---@field public tabnr                   integer
---@field public layout_type             integer                         1=changes+sbs, 2=changes only, 3=sbs only
---@field public changes                 era.m.diffview.view.workspace.IChangesLayout
---@field public history                 era.m.diffview.view.commits.ILayout
---@field public sbs_left_winnr          integer|nil
---@field public sbs_right_winnr         integer|nil
---@field public preview_generation      integer
---@field public preview_source          "changes"|"history"|nil
---@field public immersive               ?era.m.diffview.view.workspace.IImmersive

---@alias era.m.diffview.view.workspace.SidebarPane "staged"|"unstaged"|"history"

---The sidebar shows one of its panes over its whole height.
---@class era.m.diffview.view.workspace.IImmersive
---@field public panes                   era.m.diffview.view.workspace.SidebarPane[] Panes it showed before, in column order.
---@field public active                  era.m.diffview.view.workspace.SidebarPane The pane it shows.

---@class era.m.diffview.view.workspace.IOpenEntryOpts
---@field public preserve_view           boolean|nil

---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return integer
local function next_preview_generation(lyt)
  lyt.preview_generation = (lyt.preview_generation or 0) + 1
  return lyt.preview_generation
end

---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param source                         "changes"|"history"|nil
---@return integer
function M.begin_preview(lyt, source)
  lyt.preview_source = source
  return next_preview_generation(lyt)
end

---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param generation                     integer
---@return boolean
function M.owns_preview(lyt, generation)
  return lyt.preview_generation == generation and vim.api.nvim_tabpage_is_valid(lyt.tabnr)
end

---@return era.m.diffview.view.workspace.IChangesLayout
local function create_empty_changes_layout()
  return {
    staged = { stage_type = "staged", winnr = nil, bufnr = nil },
    unstaged = { stage_type = "unstaged", winnr = nil, bufnr = nil },
    last_focused_stage_type = "unstaged",
  }
end

---@param ...                            integer|nil
---@return integer|nil
local function first_valid_window(...)
  for index = 1, select("#", ...) do
    local winnr = select(index, ...) ---@type integer|nil
    if winnr and vim.api.nvim_win_is_valid(winnr) then
      return winnr
    end
  end
end

---@param tabnr                          integer
---@return era.m.diffview.view.commits.ILayout
local function create_empty_history_layout(tabnr)
  return {
    tabnr = tabnr,
    layout_type = 2,
    commits_winnr = nil,
    commits_bufnr = nil,
    filetree_winnr = nil,
    filetree_bufnr = nil,
    sbs_left_winnr = nil,
    sbs_right_winnr = nil,
    title = "History",
  }
end

---@param history                        era.m.diffview.view.commits.ILayout
---@return integer
local function create_history_buffer(history)
  local bufnr = pane_commits.create_buffer() ---@type integer
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = bufnr })
  history.commits_bufnr = bufnr
  return bufnr
end

---@param winnr                         integer
local function apply_history_winopts(winnr)
  pane_commits.apply_winopts(winnr)
  -- History does not need the active-commit sign; keep one visual spacer before its content.
  vim.api.nvim_set_option_value("signcolumn", "no", { win = winnr, scope = "local" })
  vim.api.nvim_set_option_value("statuscolumn", " ", { win = winnr, scope = "local" })
end

---Shows History in `winnr`, in a new buffer once the last one is gone.
---@param history                        era.m.diffview.view.commits.ILayout
---@param winnr                          integer
---@return nil
local function attach_history(history, winnr)
  history.commits_winnr = winnr
  local bufnr = history.commits_bufnr ---@type integer|nil
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    bufnr = create_history_buffer(history)
  end
  -- A reused pane window fixes its buffer until released.
  vim.api.nvim_set_option_value("winfixbuf", false, { win = winnr, scope = "local" })
  vim.api.nvim_win_set_buf(winnr, bufnr)
  apply_history_winopts(winnr)
end

---@param history                        era.m.diffview.view.commits.ILayout
---@param anchor_winnr                   integer
---@return nil
local function create_history_below(history, anchor_winnr)
  local history_winnr = nil ---@type integer|nil
  vim.api.nvim_win_call(anchor_winnr, function()
    vim.cmd("belowright split")
    history_winnr = vim.api.nvim_get_current_win()
  end)
  if history_winnr == nil then
    return
  end

  attach_history(history, history_winnr)
  vim.api.nvim_win_resize(history_winnr, -1, HISTORY_HEIGHT)
end

---@param changes                        era.m.diffview.view.workspace.IChangesLayout
---@param stage_type                     stl.m.diffview.StageTypeEnum
---@return integer
local function create_changes_buffer(changes, stage_type)
  local bufnr = pane_changes.create_buffer(stage_type) ---@type integer
  vim.api.nvim_create_autocmd("WinEnter", {
    buf = bufnr,
    callback = function()
      changes.last_focused_stage_type = stage_type
    end,
  })
  return bufnr
end

---Shows the Changes pane of `stage_type` in `winnr`, in a new buffer once hiding wiped the last one.
---@param changes                        era.m.diffview.view.workspace.IChangesLayout
---@param stage_type                     stl.m.diffview.StageTypeEnum
---@param winnr                          integer
---@return nil
local function attach_changes(changes, stage_type, winnr)
  local pane = changes[stage_type] ---@type era.m.diffview.view.workspace.IChangesPane
  pane.winnr = winnr
  if not pane.bufnr or not vim.api.nvim_buf_is_valid(pane.bufnr) then
    pane.bufnr = create_changes_buffer(changes, stage_type)
  end
  vim.api.nvim_set_option_value("winfixbuf", false, { win = winnr, scope = "local" })
  vim.api.nvim_win_set_buf(winnr, pane.bufnr)
  pane_changes.apply_winopts(winnr)
end

---Create the vertically stacked Staged and Unstaged sibling panes in one Changes column.
---@param anchor_winnr                  integer
---@return era.m.diffview.view.workspace.IChangesLayout
local function create_changes_layout(anchor_winnr)
  local result = layout_util.create(layout_util.vertical("staged", "unstaged", 0.5), anchor_winnr)
  local changes = create_empty_changes_layout()

  for _, stage_type in ipairs({ "staged", "unstaged" }) do
    local winnr = result.winnrs[stage_type] ---@type integer|nil
    if winnr then
      attach_changes(changes, stage_type, winnr)
    end
  end

  return changes
end

---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param stage_type                     stl.m.diffview.StageTypeEnum
---@return era.m.diffview.view.workspace.IChangesPane
function M.get_changes_pane(lyt, stage_type)
  return lyt.changes[stage_type]
end

---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return era.m.diffview.view.workspace.IChangesPane[]
function M.get_changes_panes(lyt)
  return { lyt.changes.staged, lyt.changes.unstaged }
end

---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param bufnr                          integer
---@return boolean
function M.is_changes_buffer(lyt, bufnr)
  for _, pane in ipairs(M.get_changes_panes(lyt)) do
    if pane.bufnr == bufnr then
      return true
    end
  end
  return false
end

----------------------------------------------------------------------------------------------------
-- Layout creation
----------------------------------------------------------------------------------------------------

---Create workspace layout in new tab
---@param layout_type                    integer|nil                     1=changes+sbs (default), 2=changes only, 3=sbs only
---@return era.m.diffview.view.workspace.ILayout
function M.create_layout(layout_type)
  layout_type = layout_type or 1

  -- Create new tab at the end
  vim.cmd("$tabnew")
  local tabnr = vim.api.nvim_get_current_tabpage()
  vim.t[tabnr].tabtype = stl.e.TabTypeEnum.DIFFVIEW_WORKSPACE

  ---@type era.m.diffview.view.workspace.ILayout
  local lyt = {
    tabnr = tabnr,
    layout_type = layout_type,
    changes = create_empty_changes_layout(),
    history = create_empty_history_layout(tabnr),
    sbs_left_winnr = nil,
    sbs_right_winnr = nil,
    preview_generation = 0,
    preview_source = nil,
  }

  if layout_type == 1 then
    -- Layout 1: changes + sbs
    lyt = M.__create_layout_full__(tabnr)
  elseif layout_type == 2 then
    -- Layout 2: changes only
    lyt = M.__create_layout_changes_only__(tabnr)
  elseif layout_type == 3 then
    -- Layout 3: sbs only
    lyt = M.__create_layout_sbs_only__(tabnr)
  else
    lyt = M.__create_layout_full__(tabnr)
  end

  lyt.layout_type = layout_type

  return lyt
end

---Create full layout: changes + sbs
---@param tabnr                          integer
---@return era.m.diffview.view.workspace.ILayout
function M.__create_layout_full__(tabnr)
  local pivot_winnr = vim.api.nvim_get_current_win()

  -- Create changes window on the left
  vim.cmd("topleft vsplit")
  local changes_anchor_winnr = vim.api.nvim_get_current_win()
  vim.api.nvim_win_resize(changes_anchor_winnr, dot.context.diffview.panel_width:snapshot(), -1)
  local changes = create_changes_layout(changes_anchor_winnr)
  local history = create_empty_history_layout(tabnr)
  local history_anchor = changes.unstaged.winnr or changes.staged.winnr ---@type integer|nil
  if history_anchor then
    create_history_below(history, history_anchor)
  end

  -- Go back to pivot and create sbs windows
  vim.api.nvim_set_current_win(pivot_winnr)

  -- Create sbs using tree-based layout
  local tree = layout_util.sbs("sbs_left", "sbs_right")
  local result = layout_util.create(tree, pivot_winnr)

  local sbs_left_winnr = result.winnrs.sbs_left
  local sbs_right_winnr = result.winnrs.sbs_right
  history.sbs_left_winnr = sbs_left_winnr
  history.sbs_right_winnr = sbs_right_winnr

  -- Create null buffers for sbs
  local null_bufnr = pane_sbs.get_null_buffer()
  if sbs_left_winnr then
    vim.api.nvim_win_set_buf(sbs_left_winnr, null_bufnr)
    pane_sbs.apply_sbs_winopts(sbs_left_winnr, "sbs_left")
  end
  if sbs_right_winnr then
    vim.api.nvim_win_set_buf(sbs_right_winnr, null_bufnr)
    pane_sbs.apply_sbs_winopts(sbs_right_winnr, "sbs_right")
  end

  -- Unstaged is the default work queue until the first rendered entry selects its owning pane.
  if changes.unstaged.winnr then
    vim.api.nvim_set_current_win(changes.unstaged.winnr)
  end

  return {
    tabnr = tabnr,
    layout_type = 1,
    changes = changes,
    history = history,
    sbs_left_winnr = sbs_left_winnr,
    sbs_right_winnr = sbs_right_winnr,
    preview_generation = 0,
    preview_source = nil,
  }
end

---Create changes only layout
---@param tabnr                          integer
---@return era.m.diffview.view.workspace.ILayout
function M.__create_layout_changes_only__(tabnr)
  local changes = create_changes_layout(vim.api.nvim_get_current_win())
  local history = create_empty_history_layout(tabnr)
  local history_anchor = changes.unstaged.winnr or changes.staged.winnr ---@type integer|nil
  if history_anchor then
    create_history_below(history, history_anchor)
  end

  if changes.unstaged.winnr then
    vim.api.nvim_set_current_win(changes.unstaged.winnr)
  end

  return {
    tabnr = tabnr,
    layout_type = 2,
    changes = changes,
    history = history,
    sbs_left_winnr = nil,
    sbs_right_winnr = nil,
    preview_generation = 0,
    preview_source = nil,
  }
end

---Create sbs only layout
---@param tabnr                          integer
---@return era.m.diffview.view.workspace.ILayout
function M.__create_layout_sbs_only__(tabnr)
  local pivot_winnr = vim.api.nvim_get_current_win()

  local tree = layout_util.sbs("sbs_left", "sbs_right")
  local result = layout_util.create(tree, pivot_winnr)

  local sbs_left_winnr = result.winnrs.sbs_left
  local sbs_right_winnr = result.winnrs.sbs_right
  local history = create_empty_history_layout(tabnr)
  history.sbs_left_winnr = sbs_left_winnr
  history.sbs_right_winnr = sbs_right_winnr

  local null_bufnr = pane_sbs.get_null_buffer()
  if sbs_left_winnr then
    vim.api.nvim_win_set_buf(sbs_left_winnr, null_bufnr)
    pane_sbs.apply_sbs_winopts(sbs_left_winnr, "sbs_left")
  end
  if sbs_right_winnr then
    vim.api.nvim_win_set_buf(sbs_right_winnr, null_bufnr)
    pane_sbs.apply_sbs_winopts(sbs_right_winnr, "sbs_right")
  end

  return {
    tabnr = tabnr,
    layout_type = 3,
    changes = create_empty_changes_layout(),
    history = history,
    sbs_left_winnr = sbs_left_winnr,
    sbs_right_winnr = sbs_right_winnr,
    preview_generation = 0,
    preview_source = nil,
  }
end

----------------------------------------------------------------------------------------------------
-- Layout management
----------------------------------------------------------------------------------------------------

---Switch to different layout
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param new_layout_type                integer
---@return era.m.diffview.view.workspace.ILayout
function M.switch_layout(lyt, new_layout_type)
  if lyt.layout_type == new_layout_type then
    return lyt
  end

  local tabnr = lyt.tabnr

  -- Close all existing windows
  M.close_windows(lyt)

  -- Create new layout
  vim.api.nvim_set_current_tabpage(tabnr)
  local new_lyt = M.create_layout(new_layout_type)
  new_lyt.tabnr = tabnr

  return new_lyt
end

---Close all windows in layout
---@param lyt                            era.m.diffview.view.workspace.ILayout
function M.close_windows(lyt)
  next_preview_generation(lyt)

  for _, pane in ipairs(M.get_changes_panes(lyt)) do
    if pane.winnr and vim.api.nvim_win_is_valid(pane.winnr) then
      pcall(vim.api.nvim_win_close, pane.winnr, true)
    end
    pane.winnr = nil
  end
  if lyt.history.commits_winnr and vim.api.nvim_win_is_valid(lyt.history.commits_winnr) then
    pcall(vim.api.nvim_win_close, lyt.history.commits_winnr, true)
  end
  lyt.history.commits_winnr = nil
  if lyt.sbs_left_winnr and vim.api.nvim_win_is_valid(lyt.sbs_left_winnr) then
    pcall(vim.api.nvim_win_close, lyt.sbs_left_winnr, true)
  end
  if lyt.sbs_right_winnr and vim.api.nvim_win_is_valid(lyt.sbs_right_winnr) then
    pcall(vim.api.nvim_win_close, lyt.sbs_right_winnr, true)
  end
end

----------------------------------------------------------------------------------------------------
-- Sidebar panes
----------------------------------------------------------------------------------------------------

---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param name                           era.m.diffview.view.workspace.SidebarPane
---@return integer|nil
local function sidebar_winnr(lyt, name)
  if name == "history" then
    return first_valid_window(lyt.history.commits_winnr)
  end
  return first_valid_window(lyt.changes[name].winnr)
end

---Opens a window for the sidebar pane `name` with the Ex `split` command run from `ref_winnr`.
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param name                           era.m.diffview.view.workspace.SidebarPane
---@param ref_winnr                      integer
---@param split                          string
---@return integer
local function open_sidebar_pane(lyt, name, ref_winnr, split)
  local winnr = ref_winnr ---@type integer
  vim.api.nvim_win_call(ref_winnr, function()
    vim.cmd(split)
    winnr = vim.api.nvim_get_current_win()
  end)
  if name == "history" then
    attach_history(lyt.history, winnr)
  else
    ---@cast name stl.m.diffview.StageTypeEnum
    attach_changes(lyt.changes, name, winnr)
  end
  return winnr
end

---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param name                           era.m.diffview.view.workspace.SidebarPane
---@return nil
local function hide_sidebar_pane(lyt, name)
  local winnr = sidebar_winnr(lyt, name)
  if winnr then
    era.m.maximize.restore(winnr)
    vim.api.nvim_win_hide(winnr)
  end
  if name == "history" then
    lyt.history.commits_winnr = nil
  else
    lyt.changes[name].winnr = nil
  end
end

---Makes `name` the only sidebar pane, over the whole sidebar or in a new one beside SBS.
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param name                           era.m.diffview.view.workspace.SidebarPane
---@return integer|nil
local function show_alone(lyt, name)
  local winnr = sidebar_winnr(lyt, name)
  -- Resizing can move the cursor of a window ('splitkeep', 'scrolloff'); the pane keeps the view it had.
  local view = winnr and vim.api.nvim_win_call(winnr, vim.fn.winsaveview)
  if not winnr then
    local ref_winnr = sidebar_winnr(lyt, "staged") or sidebar_winnr(lyt, "unstaged") or sidebar_winnr(lyt, "history")
    if ref_winnr then
      winnr = open_sidebar_pane(lyt, name, ref_winnr, "aboveleft split")
    else
      ref_winnr = first_valid_window(lyt.sbs_left_winnr, lyt.sbs_right_winnr)
      if not ref_winnr then
        return nil
      end
      winnr = open_sidebar_pane(lyt, name, ref_winnr, "topleft vsplit")
      vim.api.nvim_win_resize(winnr, dot.context.diffview.panel_width:snapshot(), -1)
    end
  end
  for _, other in ipairs(SIDEBAR_PANES) do
    if other ~= name then
      hide_sidebar_pane(lyt, other)
    end
  end
  if view then
    vim.api.nvim_win_call(winnr, function()
      vim.fn.winrestview(view)
    end)
  end
  return winnr
end

----------------------------------------------------------------------------------------------------
-- Panel visibility
----------------------------------------------------------------------------------------------------

---Show changes panel (if hidden)
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return era.m.diffview.view.workspace.ILayout
function M.show_changes(lyt)
  local staged = lyt.changes.staged
  local unstaged = lyt.changes.unstaged
  if
    staged.winnr
    and vim.api.nvim_win_is_valid(staged.winnr)
    and unstaged.winnr
    and vim.api.nvim_win_is_valid(unstaged.winnr)
  then
    return lyt
  end

  -- The two windows are one logical panel; recover a partially closed panel as a pair.
  for _, pane in ipairs(M.get_changes_panes(lyt)) do
    if pane.winnr and vim.api.nvim_win_is_valid(pane.winnr) then
      M.hide_changes(lyt)
      break
    end
  end

  -- Recreate Changes above History when it is visible; otherwise restore the left column from SBS.
  local history_winnr = first_valid_window(lyt.history.commits_winnr)
  local ref_winnr = first_valid_window(history_winnr, lyt.sbs_left_winnr, lyt.sbs_right_winnr)
  if not ref_winnr then
    return lyt
  end

  vim.api.nvim_set_current_win(ref_winnr)
  if history_winnr and vim.api.nvim_win_is_valid(history_winnr) then
    vim.cmd("aboveleft split")
  else
    vim.cmd("topleft vsplit")
  end
  local anchor_winnr = vim.api.nvim_get_current_win()
  vim.api.nvim_win_resize(anchor_winnr, dot.context.diffview.panel_width:snapshot(), -1)
  local result = layout_util.create(layout_util.vertical("staged", "unstaged", 0.5), anchor_winnr)

  for _, stage_type in ipairs({ "staged", "unstaged" }) do
    local winnr = result.winnrs[stage_type] ---@type integer|nil
    if winnr then
      attach_changes(lyt.changes, stage_type, winnr)
    end
  end
  M.sync_changes_heights(lyt)

  return lyt
end

---Hide changes panel
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return era.m.diffview.view.workspace.ILayout
function M.hide_changes(lyt)
  local has_reference = (lyt.sbs_left_winnr and vim.api.nvim_win_is_valid(lyt.sbs_left_winnr))
    or (lyt.sbs_right_winnr and vim.api.nvim_win_is_valid(lyt.sbs_right_winnr))
    or (lyt.history.commits_winnr and vim.api.nvim_win_is_valid(lyt.history.commits_winnr))
  if not has_reference then
    return lyt
  end
  hide_sidebar_pane(lyt, "unstaged")
  hide_sidebar_pane(lyt, "staged")
  return lyt
end

---Show the repository History pane at the bottom of the workspace navigation column.
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return era.m.diffview.view.workspace.ILayout
function M.show_history(lyt)
  local history = lyt.history
  if history.commits_winnr and vim.api.nvim_win_is_valid(history.commits_winnr) then
    return lyt
  end

  local changes_anchor = first_valid_window(lyt.changes.unstaged.winnr, lyt.changes.staged.winnr)
  if changes_anchor then
    create_history_below(history, changes_anchor)
    M.sync_changes_heights(lyt)
    return lyt
  end

  local ref_winnr = first_valid_window(lyt.sbs_left_winnr, lyt.sbs_right_winnr)
  if not ref_winnr then
    return lyt
  end

  vim.api.nvim_set_current_win(ref_winnr)
  vim.cmd("topleft vsplit")
  local history_winnr = vim.api.nvim_get_current_win() ---@type integer
  vim.api.nvim_win_resize(history_winnr, dot.context.diffview.panel_width:snapshot(), -1)
  attach_history(history, history_winnr)
  return lyt
end

---Hide the repository History pane while preserving its buffer and state.
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return era.m.diffview.view.workspace.ILayout
function M.hide_history(lyt)
  local has_reference = (lyt.sbs_left_winnr and vim.api.nvim_win_is_valid(lyt.sbs_left_winnr))
    or (lyt.sbs_right_winnr and vim.api.nvim_win_is_valid(lyt.sbs_right_winnr))
  for _, pane in ipairs(M.get_changes_panes(lyt)) do
    has_reference = has_reference or (pane.winnr ~= nil and vim.api.nvim_win_is_valid(pane.winnr))
  end
  if not has_reference then
    return lyt
  end

  hide_sidebar_pane(lyt, "history")
  M.sync_changes_heights(lyt)
  return lyt
end

---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return era.m.diffview.view.workspace.ILayout
function M.toggle_history(lyt)
  if lyt.history.commits_winnr and vim.api.nvim_win_is_valid(lyt.history.commits_winnr) then
    return M.hide_history(lyt)
  end
  return M.show_history(lyt)
end

---Toggle Changes and History as one workspace sidebar.
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return era.m.diffview.view.workspace.ILayout
---@return boolean visible
function M.toggle_sidebar(lyt)
  if #M.sidebar_panes(lyt) > 0 then
    if not first_valid_window(lyt.sbs_left_winnr, lyt.sbs_right_winnr) then
      return lyt, true
    end
    M.hide_changes(lyt)
    M.hide_history(lyt)
    return lyt, false
  end

  if lyt.immersive then
    show_alone(lyt, lyt.immersive.active)
  else
    M.show_changes(lyt)
    M.show_history(lyt)
  end
  return lyt, #M.sidebar_panes(lyt) > 0
end

----------------------------------------------------------------------------------------------------
-- Immersive sidebar
----------------------------------------------------------------------------------------------------

---The sidebar panes on screen, in column order.
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return era.m.diffview.view.workspace.SidebarPane[]
function M.sidebar_panes(lyt)
  return vim.tbl_filter(function(name)
    return sidebar_winnr(lyt, name) ~= nil
  end, SIDEBAR_PANES)
end

---Whether one of the sidebar panes is maximized.
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return boolean
function M.is_sidebar_maximized(lyt)
  for _, name in ipairs(SIDEBAR_PANES) do
    local winnr = sidebar_winnr(lyt, name)
    if winnr and era.m.maximize.is_maximized(winnr) then
      return true
    end
  end
  return false
end

---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param winnr                          integer
---@return era.m.diffview.view.workspace.SidebarPane|nil
function M.sidebar_pane_at(lyt, winnr)
  for _, name in ipairs(SIDEBAR_PANES) do
    if sidebar_winnr(lyt, name) == winnr then
      return name
    end
  end
  return nil
end

---Shows `name` alone in the immersive sidebar, which returns to it as well when immersive mode ends. Staged and Unstaged
---return as one Changes panel.
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param name                           era.m.diffview.view.workspace.SidebarPane
---@return integer|nil
function M.show_immersive(lyt, name)
  local immersive = assert(lyt.immersive, "the sidebar is not immersive")
  local panes = immersive.panes
  immersive.panes = vim.tbl_filter(function(pane)
    return pane == name or vim.tbl_contains(panes, pane) or (name ~= "history" and pane ~= "history")
  end, SIDEBAR_PANES)
  immersive.active = name
  return show_alone(lyt, name)
end

---Brings back the panes the sidebar showed before immersive mode, around the pane it shows and in column order, at
---their default heights. A hidden sidebar stays hidden.
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return nil
function M.leave_immersive(lyt)
  local immersive = lyt.immersive
  lyt.immersive = nil
  local winnr = immersive and sidebar_winnr(lyt, immersive.active)
  if not immersive or not winnr then
    return
  end
  local view = vim.api.nvim_win_call(winnr, vim.fn.winsaveview)
  local anchor, above = winnr, true
  for _, name in ipairs(immersive.panes) do
    if name == immersive.active then
      above = false
    elseif above then
      open_sidebar_pane(lyt, name, winnr, "aboveleft split")
    else
      anchor = open_sidebar_pane(lyt, name, anchor, "belowright split")
    end
  end
  M.sync_changes_heights(lyt)
  vim.api.nvim_win_call(winnr, function()
    vim.fn.winrestview(view)
  end)
end

---Shows only `name` in the sidebar, or brings back the panes it showed before.
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param name                           era.m.diffview.view.workspace.SidebarPane The pane the sidebar keeps.
---@return nil
function M.toggle_immersive(lyt, name)
  if lyt.immersive then
    M.leave_immersive(lyt)
    return
  end
  lyt.immersive = { panes = M.sidebar_panes(lyt), active = name }
  show_alone(lyt, name)
end

---Focuses the sidebar pane `step` places after the current one, wrapping; the immersive sidebar shows it in place of
---the current pane.
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param step                           integer
---@return era.m.diffview.view.workspace.SidebarPane|nil
function M.cycle_sidebar(lyt, step)
  local current = M.sidebar_pane_at(lyt, vim.api.nvim_get_current_win())
  local panes = lyt.immersive and lyt.immersive.panes or M.sidebar_panes(lyt)
  local index = current and stl.table.find_index(panes, current)
  if not index or #panes < 2 then
    return nil
  end
  local name = panes[stl.fn.navigate_circular(index, step, #panes)]
  local winnr = lyt.immersive and M.show_immersive(lyt, name) or sidebar_winnr(lyt, name)
  if winnr then
    vim.api.nvim_set_current_win(winnr)
  end
  return name
end

----------------------------------------------------------------------------------------------------
-- Focus management
----------------------------------------------------------------------------------------------------

---Focus one Changes pane, defaulting to the last focused sibling.
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@param stage_type                     stl.m.diffview.StageTypeEnum|nil
---@return boolean
function M.focus_changes(lyt, stage_type)
  local preferred_stage_type = stage_type or lyt.changes.last_focused_stage_type or "unstaged"
  local fallback_stage_type = preferred_stage_type == "staged" and "unstaged" or "staged"
  local preferred = M.get_changes_pane(lyt, preferred_stage_type)
  local fallback = M.get_changes_pane(lyt, fallback_stage_type)
  for _, pane in ipairs({ preferred, fallback }) do
    if pane.winnr and vim.api.nvim_win_is_valid(pane.winnr) then
      lyt.changes.last_focused_stage_type = pane.stage_type
      vim.api.nvim_set_current_win(pane.winnr)
      return true
    end
  end
  return false
end

---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return boolean
function M.focus_history(lyt)
  local winnr = lyt.history.commits_winnr
  if winnr and vim.api.nvim_win_is_valid(winnr) then
    vim.api.nvim_set_current_win(winnr)
    return true
  end
  return false
end

----------------------------------------------------------------------------------------------------
-- Validation
----------------------------------------------------------------------------------------------------

---Check if layout is still valid
---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return boolean
function M.is_valid(lyt)
  if not vim.api.nvim_tabpage_is_valid(lyt.tabnr) then
    return false
  end

  -- At least one window must be valid
  local has_valid = false
  for _, pane in ipairs(M.get_changes_panes(lyt)) do
    if pane.winnr and vim.api.nvim_win_is_valid(pane.winnr) then
      has_valid = true
    end
  end
  if lyt.history.commits_winnr and vim.api.nvim_win_is_valid(lyt.history.commits_winnr) then
    has_valid = true
  end
  if lyt.sbs_left_winnr and vim.api.nvim_win_is_valid(lyt.sbs_left_winnr) then
    has_valid = true
  end
  if lyt.sbs_right_winnr and vim.api.nvim_win_is_valid(lyt.sbs_right_winnr) then
    has_valid = true
  end

  return has_valid
end

----------------------------------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------------------------------

---Destroy layout and close tab
---@param lyt                            era.m.diffview.view.workspace.ILayout
function M.destroy(lyt)
  next_preview_generation(lyt)

  -- Give a previewed working-tree buffer its own window options back.
  if lyt.sbs_left_winnr then
    pane_sbs.restore_winopts(lyt.sbs_left_winnr)
  end
  if lyt.sbs_right_winnr then
    pane_sbs.restore_winopts(lyt.sbs_right_winnr)
  end

  -- A pane window outlives the session as the last window of the last tab.
  for _, name in ipairs(SIDEBAR_PANES) do
    local winnr = sidebar_winnr(lyt, name)
    if winnr then
      layout_util.release_pane_win(winnr)
    end
  end

  -- Clean up Changes buffers.
  for _, pane in ipairs(M.get_changes_panes(lyt)) do
    if pane.bufnr and vim.api.nvim_buf_is_valid(pane.bufnr) then
      pcall(vim.api.nvim_buf_delete, pane.bufnr, { force = true })
    end
  end
  if lyt.history.commits_bufnr and vim.api.nvim_buf_is_valid(lyt.history.commits_bufnr) then
    pcall(vim.api.nvim_buf_delete, lyt.history.commits_bufnr, { force = true })
  end

  -- Close tab if it still exists
  if vim.api.nvim_tabpage_is_valid(lyt.tabnr) then
    local tabs = vim.api.nvim_list_tabpages()
    if #tabs > 1 then
      local tabnr_num = vim.api.nvim_tabpage_get_number(lyt.tabnr)
      pcall(function()
        vim.cmd("tabclose " .. tabnr_num)
      end)
    end
  end
end

----------------------------------------------------------------------------------------------------
-- Rendering
----------------------------------------------------------------------------------------------------

---Project the complete workspace snapshot into the entries visible in the Changes panes.
---@param entries                        era.m.diffview.IFileEntry[]
---@return era.m.diffview.IFileEntry[]
function M.get_visible_entries(entries)
  if dot.context.diffview.flag_untracked:snapshot() then
    return entries
  end

  local visible = {} ---@type era.m.diffview.IFileEntry[]
  for _, entry in ipairs(entries) do
    if entry.status ~= "?" then
      visible[#visible + 1] = entry
    end
  end
  return visible
end

---@class era.m.diffview.view.workspace.IHeightAllocation
---@field public staged                 integer
---@field public unstaged               integer
---@field public history                integer

---Allocate the navigation column: History shows one content row and Unstaged receives an odd remainder.
---@param total_height                   integer
---@param history_visible                boolean
---@return era.m.diffview.view.workspace.IHeightAllocation
function M.__allocate_changes_heights__(total_height, history_visible)
  local minimum_height = history_visible and 4 or 2 ---@type integer
  total_height = math.max(minimum_height, total_height)
  local history_height = history_visible and HISTORY_HEIGHT or 0 ---@type integer
  local changes_height = total_height - history_height ---@type integer
  local staged_height = math.floor(changes_height / 2) ---@type integer
  return {
    staged = staged_height,
    unstaged = changes_height - staged_height,
    history = history_height,
  }
end

---@class era.m.diffview.view.workspace.IChangesSize
---@field public winnrs                  string Visible Changes windows, joined.
---@field public widths                  string Their widths, joined.
---@field public width                   integer|nil The first visible pane's width.
---@field public columns                 integer
---@field public lines                   integer

---@class era.m.diffview.view.workspace.IChangesResize
---@field public render                  boolean
---@field public remember_width          integer|nil A width the user chose for Changes.
---@field public sync_heights            boolean

---@param lyt                            era.m.diffview.view.workspace.ILayout
---@return era.m.diffview.view.workspace.IChangesSize
function M.measure_changes(lyt)
  local winnrs, widths = {}, {} ---@type string[], string[]
  local width = nil ---@type integer|nil
  for _, pane in ipairs(M.get_changes_panes(lyt)) do
    if pane.winnr and vim.api.nvim_win_is_valid(pane.winnr) then
      local pane_width = vim.api.nvim_win_get_width(pane.winnr) ---@type integer
      winnrs[#winnrs + 1] = tostring(pane.winnr)
      widths[#widths + 1] = tostring(pane_width)
      width = width or pane_width
    end
  end
  return {
    winnrs = table.concat(winnrs, "|"),
    widths = table.concat(widths, "|"),
    width = width,
    columns = vim.api.nvim_get_option_value("columns", {}),
    lines = vim.api.nvim_get_option_value("lines", {}),
  }
end

---What a resize between two measurements calls for: Changes render again when their width changes, a width
---changed in the same windows by the same terminal is the user's, and a terminal height change resyncs heights.
---@param previous                       era.m.diffview.view.workspace.IChangesSize
---@param current                        era.m.diffview.view.workspace.IChangesSize
---@return era.m.diffview.view.workspace.IChangesResize
function M.changes_resize(previous, current)
  if current.winnrs == previous.winnrs and current.widths == previous.widths then
    return { render = false, sync_heights = current.lines ~= previous.lines }
  end
  if current.winnrs == "" then
    return { render = false, sync_heights = false }
  end
  -- A rebuilt pane inherits the preference; its clamped width is not a user resize.
  local chosen = current.winnrs == previous.winnrs and current.columns == previous.columns
  return { render = true, remember_width = chosen and current.width or nil, sync_heights = false }
end

---Synchronize the default navigation-column proportions.
---@param lyt                            era.m.diffview.view.workspace.ILayout
function M.sync_changes_heights(lyt)
  local changes = lyt.changes
  local staged_winnr = changes.staged.winnr
  local unstaged_winnr = changes.unstaged.winnr
  if
    not staged_winnr
    or not vim.api.nvim_win_is_valid(staged_winnr)
    or not unstaged_winnr
    or not vim.api.nvim_win_is_valid(unstaged_winnr)
  then
    return
  end

  local history_winnr = lyt.history and lyt.history.commits_winnr or nil ---@type integer|nil
  if history_winnr and not vim.api.nvim_win_is_valid(history_winnr) then
    history_winnr = nil
  end
  -- A maximized pane holds the column until it is restored.
  if M.is_sidebar_maximized(lyt) then
    return
  end
  local total_height = vim.api.nvim_win_get_height(staged_winnr) + vim.api.nvim_win_get_height(unstaged_winnr)
  if history_winnr then
    total_height = total_height + vim.api.nvim_win_get_height(history_winnr)
  end

  local allocation = M.__allocate_changes_heights__(total_height, history_winnr ~= nil)
  if history_winnr then
    vim.api.nvim_win_resize(history_winnr, -1, allocation.history)
  end
  vim.api.nvim_win_resize(staged_winnr, -1, allocation.staged)
end

---Render the sibling Changes panes from one workspace snapshot.
---@param ctx                            era.m.diffview.view.workspace.IContext
function M.render_changes(ctx)
  local lyt = ctx.layout
  local state = ctx.state
  local entries = M.get_visible_entries(state:get_entries())
  local metadata_widths = pane_changes.measure_metadata(entries)
  local futures = {}

  for _, pane in ipairs(M.get_changes_panes(lyt)) do
    if pane.bufnr and vim.api.nvim_buf_is_valid(pane.bufnr) then
      local panel_width = config.FILETREE_WIDTH
      if pane.winnr and vim.api.nvim_win_is_valid(pane.winnr) then
        panel_width = vim.api.nvim_win_get_width(pane.winnr)
      end
      local result = pane_changes.render(entries, {
        stage_type = pane.stage_type,
        metadata_widths = metadata_widths,
        panel_width = panel_width,
      })
      futures[#futures + 1] = pane_changes.apply_to_buffer(
        pane.bufnr,
        result,
        state:get_tree(pane.stage_type),
        function()
          if not state:is_disposed() then
            M.sync_changes_heights(lyt)
            require("era.m.diffview.view.workspace.winline").render_changes(ctx)
          end
        end
      )
    end
  end

  M.sync_changes_heights(lyt)
  require("era.m.diffview.view.workspace.winline").render_changes(ctx)
  return require("stl.c.future").all(futures)
end

---Open file entry in sbs view
---@async
---@param ctx                            era.m.diffview.view.workspace.IContext
---@param entry                          era.m.diffview.IFileEntry
---@param token                          ?stl.c.CancellationToken
---@param opts                           era.m.diffview.view.workspace.IOpenEntryOpts|nil
function M.open_entry(ctx, entry, token, opts)
  local lyt = ctx.layout

  if not lyt.sbs_left_winnr or not vim.api.nvim_win_is_valid(lyt.sbs_left_winnr) then
    return
  end
  if not lyt.sbs_right_winnr or not vim.api.nvim_win_is_valid(lyt.sbs_right_winnr) then
    return
  end

  local generation = M.begin_preview(lyt, "changes")
  local function is_current()
    return lyt.preview_generation == generation
      and not ctx.state:is_disposed()
      and vim.api.nvim_win_is_valid(lyt.sbs_left_winnr)
      and vim.api.nvim_win_is_valid(lyt.sbs_right_winnr)
  end

  pane_sbs.open_diff_entry({
    left_winnr = lyt.sbs_left_winnr,
    right_winnr = lyt.sbs_right_winnr,
    entry = entry,
    loader = ctx.loader,
    token = token,
    is_current = is_current,
    preserve_view = opts and opts.preserve_view,
    get_fold_unchanged = function()
      return ctx.state:get_fold_unchanged()
    end,
  })

  if not is_current() then
    return
  end

  ctx:setup_sbs(vim.api.nvim_win_get_buf(lyt.sbs_left_winnr))
  ctx:setup_sbs(vim.api.nvim_win_get_buf(lyt.sbs_right_winnr))
end

---Clear sbs view
---@param ctx                            era.m.diffview.view.workspace.IContext
function M.clear_sbs(ctx)
  local lyt = ctx.layout
  local generation = M.begin_preview(lyt, "changes")

  if
    lyt.sbs_left_winnr
    and vim.api.nvim_win_is_valid(lyt.sbs_left_winnr)
    and lyt.sbs_right_winnr
    and vim.api.nvim_win_is_valid(lyt.sbs_right_winnr)
  then
    pane_sbs.clear(lyt.sbs_left_winnr, lyt.sbs_right_winnr, {
      is_current = function()
        return lyt.preview_generation == generation
          and not ctx.state:is_disposed()
          and vim.api.nvim_win_is_valid(lyt.sbs_left_winnr)
          and vim.api.nvim_win_is_valid(lyt.sbs_right_winnr)
      end,
      get_fold_unchanged = function()
        return ctx.state:get_fold_unchanged()
      end,
    })
  end
end

return M

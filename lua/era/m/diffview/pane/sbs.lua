local __module_name__ = "era.m.diffview.pane.sbs" ---@type string

---Side-by-side diff pane for diffview: buffer creation and diff display. A `content.Loader` fills the buffers
---with Git objects.
---@class era.m.diffview.pane.sbs
local M = {}

----------------------------------------------------------------------------------------------------
-- Constants
----------------------------------------------------------------------------------------------------

local config = require("era.m.diffview.config")
local util = require("era.m.diffview.util")

---@type table<string, any>
local BUFOPTS_SBS = config.BUFOPTS_SBS

---@type table<string, any>
local BUFOPTS_PANEL = config.BUFOPTS_PANEL

---@type era.m.diffview.IWinopts
local WINOPTS_SBS = config.WINOPTS_SBS

---@type string[]
local TRACKED_WINOPTS = config.TRACKED_WINOPTS

---@param fold_unchanged                boolean
---@return integer
local function get_foldlevel(fold_unchanged)
  if fold_unchanged then return WINOPTS_SBS.foldlevel end
  return 99
end

---@param winnr                         integer
---@param fold_unchanged                boolean
local function apply_foldlevel(winnr, fold_unchanged)
  if not vim.api.nvim_win_is_valid(winnr) then return end

  local level = get_foldlevel(fold_unchanged)
  local bufnr = vim.api.nvim_win_get_buf(winnr) ---@type integer
  local current = vim.api.nvim_get_option_value("foldlevel", { win = winnr, scope = "local" }) ---@type integer
  if current ~= level then vim.api.nvim_set_option_value("foldlevel", level, { win = winnr, scope = "local" }) end

  local command = level <= 0 and "zM" or "zR" ---@type string
  vim.schedule(function()
    if not vim.api.nvim_win_is_valid(winnr) or vim.api.nvim_win_get_buf(winnr) ~= bufnr then return end
    pcall(vim.api.nvim_win_call, winnr, function()
      vim.cmd("silent! normal! " .. command)
    end)
  end)
end

----------------------------------------------------------------------------------------------------
-- Null buffer management
----------------------------------------------------------------------------------------------------

local null_bufnr = nil ---@type integer|nil

---Get or create the null buffer (for deleted files or binary files)
---@return integer
function M.get_null_buffer()
  if null_bufnr and vim.api.nvim_buf_is_valid(null_bufnr) then return null_bufnr end

  -- Check if there's already a buffer with this name
  local existing = stl.nvim.buf.locate_bufnr("diffview://null") ---@type integer|nil
  if existing ~= nil and vim.api.nvim_buf_is_valid(existing) then
    null_bufnr = existing
    return null_bufnr
  end

  null_bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(null_bufnr, "diffview://null")

  for opt, val in pairs(BUFOPTS_PANEL) do
    vim.api.nvim_set_option_value(opt, val, { buf = null_bufnr })
  end
  -- A preview can hand the null buffer from one side to the other: wiped once the first window let go of it, it
  -- would be an invalid buffer by the time the second window took it.
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = null_bufnr })
  vim.api.nvim_set_option_value("filetype", config.FT.SBS, { buf = null_bufnr })

  return null_bufnr
end

----------------------------------------------------------------------------------------------------
-- Buffer creation and management
----------------------------------------------------------------------------------------------------

---Create or find a side-by-side buffer
---@param name                          string                          unique buffer name
---@return integer                      bufnr
function M.create_sbs_buffer(name)
  local existing = stl.nvim.buf.locate_bufnr(name) ---@type integer|nil
  if existing ~= nil then return existing end

  local bufnr = vim.api.nvim_create_buf(false, false)
  vim.api.nvim_buf_set_name(bufnr, name)

  for opt, val in pairs(BUFOPTS_SBS) do
    vim.api.nvim_set_option_value(opt, val, { buf = bufnr })
  end
  vim.api.nvim_set_option_value("filetype", config.FT.SBS, { buf = bufnr })

  return bufnr
end

---Find or create a local file buffer
---@param filepath                      string                          absolute path
---@return integer                      bufnr
function M.find_or_create_local_buffer(filepath)
  local bufnr = stl.nvim.buf.locate_bufnr(filepath) ---@type integer|nil
  if bufnr ~= nil then
    vim.api.nvim_set_option_value("buflisted", true, { buf = bufnr })
    return bufnr
  end

  bufnr = vim.fn.bufadd(filepath)
  vim.fn.bufload(bufnr)
  vim.api.nvim_set_option_value("buflisted", true, { buf = bufnr })

  return bufnr
end

----------------------------------------------------------------------------------------------------
-- Request ownership
----------------------------------------------------------------------------------------------------

---@param token                         stl.c.CancellationToken|nil
---@param is_current                    (fun(): boolean)|nil
---@return boolean
local function is_request_current(token, is_current)
  return (not token or not token:is_cancelled()) and (not is_current or is_current())
end

----------------------------------------------------------------------------------------------------
-- Window options management
----------------------------------------------------------------------------------------------------

---Working-tree buffers that side-by-side windows show, by window, with the window options each brought in.
---@type table<integer, { bufnr: integer, winopts: table<string, any> }>
local borrowed = {}

---@type integer|nil
local group = nil

---Gives a working-tree buffer its own window options back when its side-by-side window closes, even with its tab:
---the closing window still records the options its buffer leaves with. Neovim would skip the options of a diff
---window, but 'diffopt' "closeoff" turns 'diff' off in the side that closes last.
local function watch_closing()
  if group then return end
  group = vim.api.nvim_create_augroup(__module_name__, { clear = true })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(args)
      local winnr = tonumber(args.match) ---@type integer|nil
      if winnr and borrowed[winnr] then M.restore_winopts(winnr) end
    end,
  })
end

---Remembers the window options a working-tree buffer brought into side-by-side window `winnr`, before the window
---turns it into a diff side.
---@param winnr                         integer
---@param bufnr                         integer
local function borrow(winnr, bufnr)
  if not util.is_worktree_buffer(bufnr) then return end
  local winopts = {} ---@type table<string, any>
  for _, opt in ipairs(TRACKED_WINOPTS) do
    winopts[opt] = vim.api.nvim_get_option_value(opt, { win = winnr, scope = "local" })
  end
  borrowed[winnr] = { bufnr = bufnr, winopts = winopts }
  watch_closing()
end

---Gives the working-tree buffer in side-by-side window `winnr` its own window options back. Call it before the
---buffer leaves the window: Neovim hands the options a buffer leaves a window with to the next window that shows it.
---@param winnr                         integer
function M.restore_winopts(winnr)
  local entry = borrowed[winnr]
  borrowed[winnr] = nil
  if entry and vim.api.nvim_win_is_valid(winnr) and vim.api.nvim_win_get_buf(winnr) == entry.bufnr then
    for opt, value in pairs(entry.winopts) do
      vim.api.nvim_set_option_value(opt, value, { win = winnr, scope = "local" })
    end
  end
end

----------------------------------------------------------------------------------------------------
-- winhighlight generation
----------------------------------------------------------------------------------------------------

---Generate winhighlight string for sbs windows
---@param panel_type                    "sbs_left"|"sbs_right"
---@return string
local function gen_winhl(panel_type)
  local parts = {
    "CursorLine:m_dv_cursorline",
    "EndOfBuffer:m_dv_eob",
    "FoldColumn:m_dv_normal",
    "Normal:m_dv_normal",
    "SignColumn:m_dv_normal",
    "WinSeparator:m_dv_winsep",
  }

  if panel_type == "sbs_left" then
    vim.list_extend(parts, {
      "DiffAdd:m_dv_del",
      "DiffChange:m_dv_del",
      "DiffDelete:m_dv_del_dim",
      "DiffText:m_dv_del_inline",
    })
  elseif panel_type == "sbs_right" then
    vim.list_extend(parts, {
      "DiffAdd:m_dv_add",
      "DiffChange:m_dv_add",
      "DiffDelete:m_dv_add_dim",
      "DiffText:m_dv_add_inline",
    })
  end

  return table.concat(parts, ",")
end

---Apply side-by-side window options (non-diff options only, for immediate display)
---@param winnr                         integer
---@param panel_type                    "sbs_left"|"sbs_right"
function M.apply_sbs_winopts(winnr, panel_type)
  if not vim.api.nvim_win_is_valid(winnr) then return end

  -- Apply non-blocking options immediately
  vim.api.nvim_set_option_value("winhighlight", gen_winhl(panel_type), { win = winnr, scope = "local" })
  vim.api.nvim_set_option_value("foldcolumn", WINOPTS_SBS.foldcolumn, { win = winnr, scope = "local" })
end

---Apply diff-related window options (deferred to avoid blocking UI)
---@param winnr                         integer
---@param fold_unchanged                boolean
function M.apply_sbs_diff_winopts(winnr, fold_unchanged)
  if not vim.api.nvim_win_is_valid(winnr) then return end

  ---@diagnostic disable-next-line: spell-check
  vim.api.nvim_set_option_value("cursorbind", WINOPTS_SBS.cursorbind, { win = winnr, scope = "local" })
  vim.api.nvim_set_option_value("scrollbind", WINOPTS_SBS.scrollbind, { win = winnr, scope = "local" })
  vim.api.nvim_set_option_value("foldenable", WINOPTS_SBS.foldenable, { win = winnr, scope = "local" })
  vim.api.nvim_set_option_value("foldmethod", WINOPTS_SBS.foldmethod, { win = winnr, scope = "local" })
  vim.api.nvim_set_option_value("diff", WINOPTS_SBS.diff, { win = winnr, scope = "local" })
  apply_foldlevel(winnr, fold_unchanged)
end

---@param left_winnr                    integer|nil
---@param right_winnr                   integer|nil
---@param fold_unchanged                boolean
function M.apply_fold_unchanged_pair(left_winnr, right_winnr, fold_unchanged)
  if left_winnr then apply_foldlevel(left_winnr, fold_unchanged) end
  if right_winnr then apply_foldlevel(right_winnr, fold_unchanged) end
end

----------------------------------------------------------------------------------------------------
-- Side-by-side view opening
----------------------------------------------------------------------------------------------------

---One side of a preview: the Git object to load and the buffer it fills.
---@class era.m.diffview.pane.sbs.ISide
---@field public object                 string
---@field public bufnr                  integer
---@field public object_name            ?string The object a status snapshot captured; loading skips resolving it.

---Loads both sides at once and settles when both have: whether both loaded and the request is still current, and
---whether either rewrote its buffer. An error in one side is raised once the other has settled too.
---@async
---@param loader                        era.m.diffview.content.Loader
---@param left                          era.m.diffview.pane.sbs.ISide
---@param right                         era.m.diffview.pane.sbs.ISide
---@param opts                          era.m.diffview.content.ILoadOpts
---@return boolean current
---@return boolean content_changed
local function load_pair(loader, left, right, opts)
  ---@param side                        era.m.diffview.pane.sbs.ISide
  ---@return stl.c.Future
  local function start_load(side)
    return stl.c.Future.new(function(resolve)
      stl.async.run(function()
        local ok, result = xpcall(function()
          local loaded, content_changed = loader:load(side.object, side.bufnr, {
            token = opts.token,
            is_current = opts.is_current,
            before_write = opts.before_write,
            object_name = side.object_name,
          })
          return { loaded = loaded, content_changed = content_changed }
        end, debug.traceback)
        if ok then
          resolve(result)
        else
          resolve({ loaded = false, content_changed = false, err = result })
        end
      end)
    end)
  end

  local results = stl.c.Future.all({ start_load(left), start_load(right) }):await()
  local left_result = results[1] ---@type { loaded: boolean, content_changed: boolean, err: string|nil }
  local right_result = results[2] ---@type { loaded: boolean, content_changed: boolean, err: string|nil }
  if left_result.err then error(left_result.err, 0) end
  if right_result.err then error(right_result.err, 0) end
  return left_result.loaded and right_result.loaded and is_request_current(opts.token, opts.is_current),
    left_result.content_changed or right_result.content_changed
end

---@class era.m.diffview.pane.sbs.IOpenDiffOpts
---@field public left_winnr             integer
---@field public right_winnr            integer
---@field public entry                  era.m.diffview.IFileEntry
---@field public loader                 era.m.diffview.content.Loader
---@field public token                  ?stl.c.CancellationToken
---@field public is_current             (fun(): boolean)|nil
---@field public preserve_view           boolean|nil
---@field public get_fold_unchanged      (fun(): boolean)|nil

---Open file entry in side-by-side view (for Git Diff staged/unstaged).
---@async
---@param opts                          era.m.diffview.pane.sbs.IOpenDiffOpts
function M.open_diff_entry(opts)
  local left_winnr = opts.left_winnr
  local right_winnr = opts.right_winnr
  local entry = opts.entry
  local loader = opts.loader
  local token = opts.token
  local is_current = opts.is_current

  if not is_request_current(token, is_current) then return end

  ---@type era.m.diffview.pane.sbs.IApplyBuffersOpts
  local apply_opts = {
    get_fold_unchanged = opts.get_fold_unchanged,
    is_current = is_current,
    preserve_view = opts.preserve_view,
    refresh_diff = entry.stage_type ~= "staged",
  }

  local function capture_views()
    if apply_opts.preserve_view ~= true or apply_opts.left_view or apply_opts.right_view then return end
    if vim.api.nvim_win_is_valid(left_winnr) then
      apply_opts.left_view = vim.api.nvim_win_call(left_winnr, vim.fn.winsaveview)
    end
    if vim.api.nvim_win_is_valid(right_winnr) then
      apply_opts.right_view = vim.api.nvim_win_call(right_winnr, vim.fn.winsaveview)
    end
  end

  ---@param object                      string
  ---@param bufnr                       integer
  ---@param resolved_object_name        string|nil
  ---@return boolean current
  local function load_content(object, bufnr, resolved_object_name)
    local loaded, content_changed = loader:load(object, bufnr, {
      token = token,
      is_current = is_current,
      before_write = capture_views,
      object_name = resolved_object_name,
    })
    if content_changed then apply_opts.refresh_diff = true end
    return loaded and is_request_current(token, is_current)
  end

  ---Load an immutable pair concurrently, then publish only after both sides settle successfully.
  ---@param left_object                 string
  ---@param left_bufnr                  integer
  ---@param left_object_name            string|nil
  ---@param right_object                string
  ---@param right_bufnr                 integer
  ---@param right_object_name           string|nil
  ---@return boolean current
  local function load_content_pair(
    left_object,
    left_bufnr,
    left_object_name,
    right_object,
    right_bufnr,
    right_object_name
  )
    local current, content_changed = load_pair(
      loader,
      { object = left_object, bufnr = left_bufnr, object_name = left_object_name },
      { object = right_object, bufnr = right_bufnr, object_name = right_object_name },
      { token = token, is_current = is_current, before_write = capture_views }
    )
    if content_changed then apply_opts.refresh_diff = true end
    return current
  end

  ---@param left_bufnr                  integer
  ---@param right_bufnr                 integer
  local function apply_buffers(left_bufnr, right_bufnr)
    if apply_opts.refresh_diff ~= false then capture_views() end
    M.__apply_buffers__(left_winnr, right_winnr, left_bufnr, right_bufnr, apply_opts)
  end

  local status = entry.status
  local filepath = entry.filepath
  local stage_type = entry.stage_type

  -- Determine what to show on left/right based on stage type and status
  local left_bufnr = nil ---@type integer|nil
  local right_bufnr = nil ---@type integer|nil

  -- Handle different cases
  if status == "U" then
    -- Conflict preview contract: compare stage 2 (ours) with the editable working tree.
    local left_name = util.gen_old_bufname(filepath, "ours")
    left_bufnr = M.create_sbs_buffer(left_name)

    local absolute_path = util.workspace_path(filepath)
    if vim.fn.filereadable(absolute_path) == 1 then
      right_bufnr = M.find_or_create_local_buffer(absolute_path)
    else
      right_bufnr = M.get_null_buffer()
    end

    if not load_content(util.index_stage_object(filepath, 2), left_bufnr) then return end
    apply_buffers(left_bufnr, right_bufnr)
  elseif status == "D" then
    -- Deleted file: show old content on left, null on right
    if stage_type == "staged" then
      -- Staged delete: HEAD -> (deleted)
      local left_name = util.gen_old_bufname(filepath, "HEAD")
      left_bufnr = M.create_sbs_buffer(left_name)
      right_bufnr = M.get_null_buffer()

      if not load_content(util.head_object(filepath), left_bufnr, entry.old_object_name) then return end
      apply_buffers(left_bufnr, right_bufnr)
    else
      -- Unstaged delete: index -> (deleted)
      local left_name = util.gen_old_bufname(filepath, "index")
      left_bufnr = M.create_sbs_buffer(left_name)
      right_bufnr = M.get_null_buffer()

      if not load_content(util.staged_object(filepath), left_bufnr, entry.old_object_name) then return end
      apply_buffers(left_bufnr, right_bufnr)
    end
  elseif status == "A" or status == "?" then
    -- Added file: show null on left, new content on right
    left_bufnr = M.get_null_buffer()

    if stage_type == "staged" then
      -- Staged add: (new) -> index
      local right_name = util.gen_index_bufname(filepath)
      right_bufnr = M.create_sbs_buffer(right_name)

      if not load_content(util.staged_object(filepath), right_bufnr, entry.new_object_name) then return end
      apply_buffers(left_bufnr, right_bufnr)
    else
      -- Unstaged add: (new) -> working tree
      local absolute_path = util.workspace_path(filepath)
      right_bufnr = M.find_or_create_local_buffer(absolute_path)

      apply_buffers(left_bufnr, right_bufnr)
    end
  elseif status == "R" or status == "C" then
    local previous = entry.prev_filepath or filepath
    local left_name = util.gen_old_bufname(previous, stage_type == "staged" and "HEAD" or "index")
    left_bufnr = M.create_sbs_buffer(left_name)

    if stage_type == "staged" then
      local right_name = util.gen_index_bufname(filepath)
      right_bufnr = M.create_sbs_buffer(right_name)
      if
        not load_content_pair(
          util.head_object(previous),
          left_bufnr,
          entry.old_object_name,
          util.staged_object(filepath),
          right_bufnr,
          entry.new_object_name
        )
      then
        return
      end
    else
      right_bufnr = M.find_or_create_local_buffer(util.workspace_path(filepath))
      if not load_content(util.staged_object(previous), left_bufnr, entry.old_object_name) then return end
    end
    apply_buffers(left_bufnr, right_bufnr)
  else
    -- Modified file: show old on left, new on right
    if stage_type == "staged" then
      -- Staged modify: HEAD -> index
      local left_name = util.gen_old_bufname(filepath, "HEAD")
      local right_name = util.gen_index_bufname(filepath)
      left_bufnr = M.create_sbs_buffer(left_name)
      right_bufnr = M.create_sbs_buffer(right_name)

      if
        not load_content_pair(
          util.head_object(filepath),
          left_bufnr,
          entry.old_object_name,
          util.staged_object(filepath),
          right_bufnr,
          entry.new_object_name
        )
      then
        return
      end

      apply_buffers(left_bufnr, right_bufnr)
    else
      -- Unstaged modify: index -> working tree
      local left_name = util.gen_old_bufname(filepath, "index")
      left_bufnr = M.create_sbs_buffer(left_name)

      local absolute_path = util.workspace_path(filepath)
      right_bufnr = M.find_or_create_local_buffer(absolute_path)

      if not load_content(util.staged_object(filepath), left_bufnr, entry.old_object_name) then return end
      apply_buffers(left_bufnr, right_bufnr)
    end
  end
end

---@class era.m.diffview.pane.sbs.IOpenCommitOpts
---@field public left_winnr             integer
---@field public right_winnr            integer
---@field public entry                  era.m.diffview.IFileEntry
---@field public commit                 era.m.diffview.ICommit
---@field public loader                 era.m.diffview.content.Loader
---@field public token                  ?stl.c.CancellationToken
---@field public is_current             (fun(): boolean)|nil
---@field public get_fold_unchanged      (fun(): boolean)|nil

---Open commit file entry in side-by-side view (for File History / Git Log).
---@async
---@param opts                          era.m.diffview.pane.sbs.IOpenCommitOpts
function M.open_commit_entry(opts)
  local left_winnr = opts.left_winnr
  local right_winnr = opts.right_winnr
  local entry = opts.entry
  local commit = opts.commit
  local token = opts.token
  local is_current = opts.is_current
  ---@type era.m.diffview.content.ILoadOpts
  local load_opts = { token = token, is_current = is_current }
  ---@param object                      string
  ---@param bufnr                       integer
  ---@return boolean
  local function load(object, bufnr)
    return (opts.loader:load(object, bufnr, load_opts))
  end
  ---@type era.m.diffview.pane.sbs.IApplyBuffersOpts
  local apply_opts = {
    get_fold_unchanged = opts.get_fold_unchanged,
    is_current = is_current,
  }

  local filepath = entry.filepath
  local parent_filepath = entry.prev_filepath or filepath
  local status = entry.status
  local hash = commit.hash

  -- Get parent hash (first parent)
  local parent_hash = hash .. "^"

  local left_bufnr = nil ---@type integer|nil
  local right_bufnr = nil ---@type integer|nil

  if status == "D" then
    -- Deleted in this commit
    local left_name = util.gen_old_bufname(parent_filepath, parent_hash)
    left_bufnr = M.create_sbs_buffer(left_name)
    right_bufnr = M.get_null_buffer()

    if not load(util.commit_object(parent_hash, parent_filepath), left_bufnr) then return end
    M.__apply_buffers__(left_winnr, right_winnr, left_bufnr, right_bufnr, apply_opts)
  elseif status == "A" then
    -- Added in this commit
    left_bufnr = M.get_null_buffer()
    local right_name = util.gen_old_bufname(filepath, hash)
    right_bufnr = M.create_sbs_buffer(right_name)

    if not load(util.commit_object(hash, filepath), right_bufnr) then return end
    M.__apply_buffers__(left_winnr, right_winnr, left_bufnr, right_bufnr, apply_opts)
  else
    -- Modified
    local left_name = util.gen_old_bufname(parent_filepath, parent_hash)
    local right_name = util.gen_old_bufname(filepath, hash)
    left_bufnr = M.create_sbs_buffer(left_name)
    right_bufnr = M.create_sbs_buffer(right_name)

    if
      not load_pair(
        opts.loader,
        { object = util.commit_object(parent_hash, parent_filepath), bufnr = left_bufnr },
        { object = util.commit_object(hash, filepath), bufnr = right_bufnr },
        load_opts
      )
    then
      return
    end

    M.__apply_buffers__(left_winnr, right_winnr, left_bufnr, right_bufnr, apply_opts)
  end
end

---@class era.m.diffview.pane.sbs.IClearOpts
---@field public is_current             (fun(): boolean)|nil
---@field public get_fold_unchanged      (fun(): boolean)|nil

---Clear side-by-side view (show null buffers on both sides)
---@param left_winnr                    integer
---@param right_winnr                   integer
---@param opts                           era.m.diffview.pane.sbs.IClearOpts|nil
function M.clear(left_winnr, right_winnr, opts)
  local null_buf = M.get_null_buffer()
  M.__apply_buffers__(left_winnr, right_winnr, null_buf, null_buf, {
    get_fold_unchanged = opts and opts.get_fold_unchanged,
    is_current = opts and opts.is_current,
  })
end

----------------------------------------------------------------------------------------------------

---@class era.m.diffview.pane.sbs.IApplyBuffersOpts
---@field public is_current             (fun(): boolean)|nil
---@field public preserve_view           boolean|nil
---@field public left_view              vim.fn.winsaveview.ret|nil
---@field public right_view             vim.fn.winsaveview.ret|nil
---@field public refresh_diff           boolean|nil
---@field public get_fold_unchanged      (fun(): boolean)|nil

---Apply buffers to side-by-side windows
---@param left_winnr                    integer
---@param right_winnr                   integer
---@param left_bufnr                    integer
---@param right_bufnr                   integer
---@param opts                           era.m.diffview.pane.sbs.IApplyBuffersOpts|nil
function M.__apply_buffers__(left_winnr, right_winnr, left_bufnr, right_bufnr, opts)
  local is_current = opts and opts.is_current
  if not is_request_current(nil, is_current) then return end

  local preserve_view = opts
    and opts.preserve_view == true
    and vim.api.nvim_win_is_valid(left_winnr)
    and vim.api.nvim_win_get_buf(left_winnr) == left_bufnr
    and vim.api.nvim_win_is_valid(right_winnr)
    and vim.api.nvim_win_get_buf(right_winnr) == right_bufnr

  if opts and preserve_view and opts.refresh_diff == false then return end

  if not preserve_view then
    -- Turn off diff mode before changing buffers to avoid Neovim recalculating diffs.
    if vim.api.nvim_win_is_valid(left_winnr) then
      vim.api.nvim_set_option_value("diff", false, { win = left_winnr, scope = "local" })
    end
    if vim.api.nvim_win_is_valid(right_winnr) then
      vim.api.nvim_set_option_value("diff", false, { win = right_winnr, scope = "local" })
    end

    if vim.api.nvim_win_is_valid(left_winnr) then
      M.restore_winopts(left_winnr)
      vim.api.nvim_win_set_buf(left_winnr, left_bufnr)
      borrow(left_winnr, left_bufnr)
      M.apply_sbs_winopts(left_winnr, "sbs_left")
    end
    if vim.api.nvim_win_is_valid(right_winnr) then
      M.restore_winopts(right_winnr)
      vim.api.nvim_win_set_buf(right_winnr, right_bufnr)
      borrow(right_winnr, right_bufnr)
      M.apply_sbs_winopts(right_winnr, "sbs_right")
    end
  end

  vim.schedule(function()
    if not is_request_current(nil, is_current) then return end

    if
      not vim.api.nvim_win_is_valid(left_winnr)
      or vim.api.nvim_win_get_buf(left_winnr) ~= left_bufnr
      or not vim.api.nvim_win_is_valid(right_winnr)
      or vim.api.nvim_win_get_buf(right_winnr) ~= right_bufnr
    then
      return
    end

    if preserve_view then
      vim.api.nvim_win_call(left_winnr, function()
        vim.cmd("silent! diffupdate")
      end)
      if opts and opts.left_view then
        vim.api.nvim_win_call(left_winnr, function()
          vim.fn.winrestview(opts.left_view)
        end)
      end
      if opts and opts.right_view then
        vim.api.nvim_win_call(right_winnr, function()
          vim.fn.winrestview(opts.right_view)
        end)
      end
      return
    end

    -- Apply diff-related options (triggers diff calculation)
    local fold_unchanged = true
    if opts and opts.get_fold_unchanged then fold_unchanged = opts.get_fold_unchanged() end
    M.apply_sbs_diff_winopts(left_winnr, fold_unchanged)
    M.apply_sbs_diff_winopts(right_winnr, fold_unchanged)

    -- Detect each side's filetype for highlighting. `:filetype detect` would also turn on detection globally.
    for _, bufnr in ipairs({ left_bufnr, right_bufnr }) do
      if vim.api.nvim_buf_is_valid(bufnr) then
        local filetype = vim.filetype.match({ buf = bufnr }) ---@type string|nil
        if filetype then vim.api.nvim_set_option_value("filetype", filetype, { buf = bufnr }) end
      end
    end
  end)
end

return M

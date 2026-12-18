---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.m.diffview.view.commits.action" ---@type string

local config = require("era.m.diffview.config")
local data = require("era.m.diffview.data")
local layout_util = require("era.m.diffview.layout")
local pane_commits = require("era.m.diffview.pane.commits")
local pane_sbs = require("era.m.diffview.pane.sbs")
local util = require("era.m.diffview.util")
local commits_view = require("era.m.diffview.view.commits.view")
local sbs_keymap = require("era.m.diffview.view.sbs_keymap")

---Commits view actions.
---@class era.m.diffview.view.commits.action
local M = {}

----------------------------------------------------------------------------------------------------
-- Local helpers
----------------------------------------------------------------------------------------------------

---Get current buffer and cursor line number
---@return integer bufnr, integer lnum
local function get_cursor_info()
  local winnr = vim.api.nvim_get_current_win() ---@type integer
  local bufnr = vim.api.nvim_win_get_buf(winnr) ---@type integer
  local lnum = vim.api.nvim_win_get_cursor(winnr)[1]
  return bufnr, lnum
end

---Get item at cursor in commits pane
---@return era.m.diffview.ICommitsItem|nil
local function get_item_at_cursor()
  local bufnr, lnum = get_cursor_info()
  return pane_commits.get_item_at_line(bufnr, lnum)
end

---The commit a file item belongs to. The filetree pane lists the files of the current commit, so its items carry none.
---@param ctx                           era.m.diffview.view.commits.IContext
---@param item                          era.m.diffview.ICommitsItem
---@return era.m.diffview.ICommit|nil
local function get_item_commit(ctx, item)
  if item.commit or not item.entry then
    return item.commit
  end
  if vim.api.nvim_get_current_buf() == ctx.layout.filetree_bufnr then
    return ctx.state:get_current_commit()
  end
  return nil
end

---Update lnum_present based on commit hash
---@param ctx                           era.m.diffview.view.commits.IContext
---@param hash                          string
---@return nil
local function update_lnum_present(ctx, hash)
  local lyt = ctx.layout

  if not lyt.commits_bufnr or not vim.api.nvim_buf_is_valid(lyt.commits_bufnr) then
    return
  end

  local lnum = pane_commits.find_commit_line(lyt.commits_bufnr, hash)
  if lnum then
    ctx.state:set_lnum_present(lnum)
  end
end

---@param commits                        era.m.diffview.ICommit[]
---@param hash                           string
---@return era.m.diffview.ICommit|nil
local function find_commit(commits, hash)
  for _, c in ipairs(commits) do
    if c.hash == hash then
      return c
    end
  end
  return nil
end

---Find the authoritative commit object in state by hash.
---@param ctx                            era.m.diffview.view.commits.IContext
---@param hash                           string
---@return era.m.diffview.ICommit|nil
local function find_commit_in_state(ctx, hash)
  return find_commit(ctx.state:get_commits(), hash)
end

---@param ctx                            era.m.diffview.view.commits.IContext
---@param commit                         era.m.diffview.ICommit
---@return string|nil
local function get_current_entry_filepath(ctx, commit)
  local current = ctx.state:get_current_entry()
  if not current or not commit.files then
    return nil
  end
  for _, entry in ipairs(commit.files) do
    if rawequal(entry, current) then
      return entry.filepath
    end
  end
  return nil
end

----------------------------------------------------------------------------------------------------
-- Selection actions
----------------------------------------------------------------------------------------------------

---Set commit at cursor as active commit (displayed in sbs)
---@param ctx                            era.m.diffview.view.commits.IContext
function M.set_active_commit(ctx)
  local item = get_item_at_cursor()
  if not item or not item.commit then
    return
  end

  local actual_commit = find_commit_in_state(ctx, item.commit.hash)
  if not actual_commit then
    return
  end

  ctx.state:set_current_commit(actual_commit)
  update_lnum_present(ctx, actual_commit.hash)
  dot.state.status.dirtier_tabline:mark_dirty()

  -- If cursor is on a file entry, also select that file and show diff
  if item.type == "file" and item.entry then
    ctx.state:set_current_entry(item.entry)
    stl.async.run(function()
      commits_view.open_entry(ctx, actual_commit, item.entry)
    end)
  elseif ctx.layout.layout_type == 5 then
    -- Layout 5: load files if needed and render filetree
    if not actual_commit.files then
      stl.async.run(function()
        M.__load_commit_files_and_render_filetree__(ctx, actual_commit)
      end)
    else
      commits_view.render_filetree(ctx)
    end
  else
    commits_view.clear_sbs(ctx)
  end
end

---Select item at cursor in commits panel
---@param ctx                            era.m.diffview.view.commits.IContext
function M.select(ctx)
  local item = get_item_at_cursor()
  if not item then
    return
  end

  if item.type == "directory" then
    M.toggle_expand(ctx)
  elseif item.type == "commit" and item.commit then
    -- In file history mode (path_filter set), directly open target file diff
    local path_filter = ctx.state:get_path_filter()
    if path_filter then
      M.__open_target_file_diff__(ctx, item.commit, path_filter)
      return
    end

    -- In layout 5 (commits_filetree), selecting a commit updates filetree
    if ctx.layout.layout_type == 5 then
      M.__select_commit_for_filetree__(ctx, item.commit)
    else
      -- Toggle expand/collapse for commit in other layouts
      M.toggle_expand(ctx)
    end
  elseif item.type == "file" and item.commit and item.entry then
    -- Open file in side-by-side view
    M.view_diff(ctx)
  end
end

---View diff at cursor
---@param ctx                            era.m.diffview.view.commits.IContext
function M.view_diff(ctx)
  local item = get_item_at_cursor()
  if not item then
    return
  end

  if item.type == "commit" and item.commit then
    -- Expand commit first if not expanded
    if not ctx.state:is_commit_expanded(item.commit.hash) then
      stl.async.run(function()
        M.__expand_commit__(ctx, item.commit)
      end)
    end
  elseif item.type == "file" and item.entry then
    local commit = get_item_commit(ctx, item)
    if not commit then
      return
    end
    -- Open file in side-by-side view
    ctx.state:set_current_commit(commit)
    ctx.state:set_current_entry(item.entry)
    update_lnum_present(ctx, commit.hash)
    dot.state.status.dirtier_tabline:mark_dirty()
    -- Layout 5 has no side-by-side windows: the diff shows in layout 2, which keeps Commits on the left.
    if ctx.layout.layout_type == 5 then
      M.switch_to_layout(ctx, 2)
    end

    stl.async.run(function()
      commits_view.open_entry(ctx, commit, item.entry)
    end)
  end
end

----------------------------------------------------------------------------------------------------
-- Expansion actions
----------------------------------------------------------------------------------------------------

---Toggle commit expansion at cursor
---@param ctx                           era.m.diffview.view.commits.IContext
---@return nil
function M.toggle_expand(ctx)
  local item = get_item_at_cursor()
  if not item or not item.commit then
    return
  end

  if item.type == "directory" and item.uuid then
    ctx.state:toggle_commit_dir(item.commit.hash, item.uuid)
    return
  end
  if item.type ~= "commit" then
    return
  end

  local is_expanded = ctx.state:is_commit_expanded(item.commit.hash)
  if is_expanded then
    -- Collapse
    ctx.state:toggle_commit_expanded(item.commit.hash)
  else
    -- Expand and load files
    stl.async.run(function()
      M.__expand_commit__(ctx, item.commit)
    end)
  end
end

---Expand commit at cursor
---@param ctx                           era.m.diffview.view.commits.IContext
---@return nil
function M.expand(ctx)
  local item = get_item_at_cursor()
  if not item or not item.commit then
    return
  end

  if item.type == "directory" and item.uuid then
    ctx.state:expand_commit_dir(item.commit.hash, item.uuid)
    return
  end
  if item.type ~= "commit" then
    return
  end

  if not ctx.state:is_commit_expanded(item.commit.hash) then
    stl.async.run(function()
      M.__expand_commit__(ctx, item.commit)
    end)
  end
end

---Collapse commit at cursor
---@param ctx                           era.m.diffview.view.commits.IContext
---@return nil
function M.collapse(ctx)
  local item = get_item_at_cursor()
  if not item or not item.commit then
    return
  end

  if item.type == "directory" and item.uuid then
    ctx.state:collapse_commit_dir(item.commit.hash, item.uuid)
    return
  end
  if item.type ~= "commit" then
    return
  end

  if ctx.state:is_commit_expanded(item.commit.hash) then
    ctx.state:toggle_commit_expanded(item.commit.hash)
  end
end

---Expands the commit or directory at the cursor or selects the file there.
---@param ctx                           era.m.diffview.view.commits.IContext
---@return nil
function M.expand_or_select(ctx)
  local item = get_item_at_cursor()
  if item and item.type == "file" then
    M.select(ctx)
    return
  end
  M.expand(ctx)
end

---Collapses the expanded commit or directory at the cursor or goes to the parent node.
---@param ctx                           era.m.diffview.view.commits.IContext
---@return nil
function M.collapse_or_parent(ctx)
  local item = get_item_at_cursor()
  if item and item.commit then
    local hash = item.commit.hash
    if
      item.type == "commit" and ctx.state:is_commit_expanded(hash)
      or item.type == "directory" and item.uuid and not ctx.state:is_commit_dir_collapsed(hash, item.uuid)
    then
      M.collapse(ctx)
      return
    end
  end
  pane_commits.goto_parent_node()
end

---Expand all commits
---@param ctx                           era.m.diffview.view.commits.IContext
---@return nil
function M.expand_all(ctx)
  local generation = ctx.state:content_generation()
  stl.async.run(function()
    ctx.state:materialization():run(function()
      if not ctx.state:owns_content_request(generation) then
        return
      end
      local commits = ctx.state:get_commits()
      local loaded = false
      local include_files = {}
      local owner = ctx.state:get_tree("commits")
      for _, commit in stl.async.ipairs(commits) do
        if not ctx.state:owns_content_request(generation) then
          return
        end
        if not commit.files then
          commit.files = data.fetch_commit_files(commit.hash)
        end
        include_files[commit.hash] = true
        local record = owner:frame() and owner:data("commit:" .. commit.hash)
        loaded = loaded or not record or not record.files_loaded or not owner:is_current()
      end
      stl.async.scheduler()
      if not ctx.state:owns_content_request(generation) then
        return
      end
      if loaded then
        local future = commits_view.render_commits(ctx, include_files)
        if future then
          future:await()
        end
      end
      if ctx.state:owns_content_request(generation) then
        for _, commit in ipairs(ctx.state:get_commits()) do
          ctx.state:materialization():restore(owner, commit.hash)
        end
        ctx.state:expand_all()
        owner:ready():await()
      end
    end)
  end)
end

---Collapse all commits
---@param ctx                           era.m.diffview.view.commits.IContext
---@return nil
function M.collapse_all(ctx)
  ctx.state:collapse_all()
end

----------------------------------------------------------------------------------------------------
-- Navigation actions
----------------------------------------------------------------------------------------------------

---Find and jump to a commit across all pages.
---@param ctx                            era.m.diffview.view.commits.IContext
function M.search_commit(ctx)
  vim.ui.input({ prompt = "Commit hash or message: " }, function(input)
    if input == nil then
      return
    end

    local query = vim.trim(input)
    if query == "" then
      return
    end

    local generation = ctx.state:begin_content_request()
    if generation == nil then
      return
    end
    ctx.state:reset_commits_page()
    stl.async.run(function()
      local path_filter = ctx.state:get_path_filter()
      local match, err = data.find_log_commit(query, path_filter)

      if not ctx.state:owns_content_request(generation) then
        return
      end
      if match == nil then
        stl.async.scheduler()
        if not ctx.state:owns_content_request(generation) then
          return
        end
        stl.reporter.warn({
          from = __module_name__,
          subject = "search_commit",
          message = err and string.format("Failed to search commits: %s", err)
            or string.format("No commit matched %q.", query),
          details = err and { error = err } or nil,
        })
        return
      end

      local per_page = config.COMMITS_PER_PAGE
      local page = math.floor((match.position - 1) / per_page) + 1
      local commits = data.fetch_log_page(page, per_page, path_filter)
      local commit = find_commit(commits, match.hash)

      stl.async.scheduler()
      if not ctx.state:owns_content_request(generation) then
        return
      end
      if commit == nil then
        stl.reporter.warn({
          from = __module_name__,
          subject = "search_commit",
          message = string.format("Failed to load commit %s.", match.hash),
        })
        return
      end

      ctx.state:set_commits_total(match.total)
      ctx.state:set_commits_page(page)
      ctx.state:collapse_all()
      ctx.state:set_commits(commits)
      ctx.state:set_current_commit(commit)
      ctx.state:set_current_entry(nil)
      local rendered = commits_view.render_commits(ctx)
      commits_view.render_filetree(ctx)
      commits_view.clear_sbs(ctx)
      -- The match may be on another page: its row and tree node exist only once the page is published.
      if rendered then
        rendered:await()
        if not ctx.state:owns_content_request(generation) then
          return
        end
      end
      update_lnum_present(ctx, commit.hash)
      M.__update_commits_cursor__(ctx, commit.hash)
      dot.state.status.dirtier_tabline:mark_dirty()
    end)
  end)
end

---Move to next item in commits panel
---@param _                             era.m.diffview.view.commits.IContext
function M.next(_)
  local winnr = vim.api.nvim_get_current_win()
  local lnum = vim.api.nvim_win_get_cursor(winnr)[1]
  local bufnr = vim.api.nvim_get_current_buf()
  local line_count = vim.api.nvim_buf_line_count(bufnr)

  if lnum < line_count then
    vim.api.nvim_win_set_cursor(winnr, { lnum + 1, 0 })
  end
end

---Move to previous item in commits panel
---@param _                             era.m.diffview.view.commits.IContext
function M.prev(_)
  local winnr = vim.api.nvim_get_current_win()
  local lnum = vim.api.nvim_win_get_cursor(winnr)[1]

  if lnum > 1 then
    vim.api.nvim_win_set_cursor(winnr, { lnum - 1, 0 })
  end
end

---Go to next page
---@param ctx                            era.m.diffview.view.commits.IContext
function M.next_page(ctx)
  local page = ctx.state:get_commits_page()
  local page_count = ctx.state:get_commits_page_count()

  if page >= page_count then
    return
  end

  local next_page = page + 1
  local generation = ctx.state:begin_content_request()
  if generation == nil then
    return
  end
  ctx.state:request_commits_page(next_page)
  ctx.state:collapse_all()
  stl.async.run(function()
    M.__refresh_page__(ctx, next_page, generation)
  end)
end

---Go to previous page
---@param ctx                            era.m.diffview.view.commits.IContext
function M.prev_page(ctx)
  local page = ctx.state:get_commits_page()

  if page <= 1 then
    return
  end

  local prev_page = page - 1
  local generation = ctx.state:begin_content_request()
  if generation == nil then
    return
  end
  ctx.state:request_commits_page(prev_page)
  ctx.state:collapse_all()
  stl.async.run(function()
    M.__refresh_page__(ctx, prev_page, generation)
  end)
end

---Navigate to next commit diff (from any window)
---@param ctx                            era.m.diffview.view.commits.IContext
function M.goto_next_commit(ctx)
  local commits = ctx.state:get_commits()
  local current = ctx.state:get_current_commit()

  if #commits == 0 then
    return
  end

  local current_idx = 0
  if current then
    for i, c in ipairs(commits) do
      if c.hash == current.hash then
        current_idx = i
        break
      end
    end
  end

  local next_idx = current_idx + 1
  if next_idx > #commits then
    next_idx = 1
  end

  local next_commit = commits[next_idx]
  ctx.state:set_current_commit(next_commit)
  update_lnum_present(ctx, next_commit.hash)
  dot.state.status.dirtier_tabline:mark_dirty()

  -- Update commits cursor
  M.__update_commits_cursor__(ctx, next_commit.hash)

  -- Clear the diff view (user needs to select file)
  commits_view.clear_sbs(ctx)
end

---Navigate to previous commit diff (from any window)
---@param ctx                            era.m.diffview.view.commits.IContext
function M.goto_prev_commit(ctx)
  local commits = ctx.state:get_commits()
  local current = ctx.state:get_current_commit()

  if #commits == 0 then
    return
  end

  local current_idx = 0
  if current then
    for i, c in ipairs(commits) do
      if c.hash == current.hash then
        current_idx = i
        break
      end
    end
  end

  local prev_idx = current_idx - 1
  if prev_idx < 1 then
    prev_idx = #commits
  end

  local prev_commit = commits[prev_idx]
  ctx.state:set_current_commit(prev_commit)
  update_lnum_present(ctx, prev_commit.hash)
  dot.state.status.dirtier_tabline:mark_dirty()

  -- Update commits cursor
  M.__update_commits_cursor__(ctx, prev_commit.hash)

  -- Clear the diff view (user needs to select file)
  commits_view.clear_sbs(ctx)
end

----------------------------------------------------------------------------------------------------
-- Utility actions
----------------------------------------------------------------------------------------------------

---Copy the file or directory path at cursor.
---@param _                             era.m.diffview.view.commits.IContext
function M.copy_filepath(_)
  local item = get_item_at_cursor()
  if not item then
    return
  end
  local filepath = item.entry and item.entry.filepath or item.filepath ---@type string|nil
  if not filepath then
    return
  end

  local paths = require("ux.filetree.path")
  era.fn.select_copy_filepath({
    filepath = paths.from_os(util.workspace_path(filepath)),
    relative = "cursor",
    row = 1,
    col = 4,
  })
end

---Yank commit hash at cursor to clipboard
---@param _                             era.m.diffview.view.commits.IContext
function M.yank_hash(_)
  local item = get_item_at_cursor()
  if not item or not item.commit then
    return
  end

  local hash = item.commit.hash
  stl.nvim.fn.copy(hash)
  stl.reporter.info({
    from = __module_name__,
    subject = "yank",
    message = string.format("Copied commit hash: %s", item.commit.abbrev_hash),
  })
end

---Show commit details in popup
---@param _                             era.m.diffview.view.commits.IContext
function M.show_details(_)
  local item = get_item_at_cursor()
  if not item or not item.commit then
    return
  end

  local commit = item.commit ---@type era.m.diffview.ICommit
  local hash = commit.hash
  local abbrev_hash = commit.abbrev_hash
  local source_tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  local source_winnr = vim.api.nvim_get_current_win() ---@type integer
  local cursor = vim.api.nvim_win_get_cursor(source_winnr) ---@type integer[]
  local screenpos = vim.fn.screenpos(source_winnr, cursor[1], cursor[2] + 1)
  ---@type era.m.diffview.view.commits.ICommitPopupAnchor
  local anchor = {
    row = math.max(0, screenpos.row - 1),
    col = math.max(0, screenpos.col - 1),
  }

  stl.async.run(function()
    -- Fetch full commit details
    local result = stl.git.exec
      .exec({
        "show",
        "--no-patch",
        "--format=fuller",
        hash,
      }, nil, nil)
      :await()

    if result.code ~= 0 then
      stl.async.scheduler()
      stl.reporter.warn({
        from = __module_name__,
        subject = "show_details",
        message = "Failed to get commit details",
      })
      return
    end

    stl.async.scheduler()
    if
      not vim.api.nvim_tabpage_is_valid(source_tabnr)
      or vim.api.nvim_get_current_tabpage() ~= source_tabnr
      or not vim.api.nvim_win_is_valid(source_winnr)
    then
      return
    end
    M.__show_commit_popup__(abbrev_hash, result.lines, anchor)
  end)
end

---Restore file to commit version
---@param ctx                            era.m.diffview.view.commits.IContext
function M.restore_file(ctx)
  local item = get_item_at_cursor()
  if not item then
    return
  end

  local commit = get_item_commit(ctx, item)
  local entry = item.entry

  if not commit or not entry then
    return
  end

  local filepath = entry.filepath

  -- Confirmation dialog
  vim.ui.select({ "Yes", "No" }, {
    prompt = string.format("Restore %s to commit %s?", filepath, commit.abbrev_hash),
  }, function(choice)
    if choice ~= "Yes" then
      return
    end

    -- Git's own checkout writes the file, so line endings, binary content and filters come out as committed.
    -- The restore takes the index lock, so it waits behind the other index writers of the repository.
    local workspace = dot.path.workspace() ---@type string
    era.m.git.index.run(workspace, function(resolve)
      stl.git.exec.exec_async(
        { "restore", "--source=" .. commit.hash, "--worktree", "--", filepath },
        { cwd = workspace },
        function(_, code, stderr)
          resolve(nil)
          if code ~= 0 then
            stl.reporter.warn({
              from = __module_name__,
              subject = "restore_file",
              message = "Failed to restore file from commit",
              details = { filepath = filepath, stderr = stderr },
            })
            return
          end

          stl.reporter.info({
            from = __module_name__,
            subject = "restore_file",
            message = string.format("Restored %s to commit %s", filepath, commit.abbrev_hash),
          })
          -- Refresh to show changes
          stl.async.run(function()
            M.refresh(ctx)
          end)
        end
      )
    end)
  end)
end

----------------------------------------------------------------------------------------------------
-- Focus actions
----------------------------------------------------------------------------------------------------

---Reveal the active commit or file in Commits, or hide Commits when it is already focused.
---@param ctx                           era.m.diffview.view.commits.IContext
---@return nil
function M.reveal(ctx)
  if ctx.layout.commits_winnr == vim.api.nvim_get_current_win() then
    commits_view.hide_commits(ctx.layout)
    return
  end

  commits_view.show_commits(ctx)

  local current = ctx.state:get_current_commit()
  local filepath = current and get_current_entry_filepath(ctx, current) or nil
  if current and filepath then
    local generation = ctx.state:content_generation()
    stl.async.run(function()
      M.__expand_commit__(ctx, current)
      if ctx.state:owns_content_request(generation) then
        M.__update_commits_cursor__(ctx, current.hash, filepath)
      end
    end)
  else
    commits_view.render_commits(ctx)
    if current then
      M.__update_commits_cursor__(ctx, current.hash)
    end
  end
  commits_view.focus_commits(ctx.layout)
end

---Focus commits panel
---@param ctx                            era.m.diffview.view.commits.IContext
function M.focus_commits(ctx)
  commits_view.focus_commits(ctx.layout)
end

---Focus filetree panel
---@param ctx                            era.m.diffview.view.commits.IContext
function M.focus_filetree(ctx)
  commits_view.focus_filetree(ctx.layout)
end

---Focus left sbs window
---@param ctx                            era.m.diffview.view.commits.IContext
function M.focus_left(ctx)
  commits_view.focus_left(ctx.layout)
end

---Focus right sbs window
---@param ctx                            era.m.diffview.view.commits.IContext
function M.focus_right(ctx)
  commits_view.focus_right(ctx.layout)
end

---Scroll the window under the mouse without changing focus.
---@param direction                      "down"|"up"
function M.scroll_mouse(direction)
  layout_util.scroll_mouse(direction)
end

---Cycle focus between panels
---@param ctx                            era.m.diffview.view.commits.IContext
function M.cycle_focus(ctx)
  commits_view.cycle_focus(ctx.layout)
end

----------------------------------------------------------------------------------------------------
-- Panel visibility
----------------------------------------------------------------------------------------------------

---Toggle commits panel visibility
---@param ctx                            era.m.diffview.view.commits.IContext
function M.toggle_commits(ctx)
  ctx.layout = commits_view.toggle_commits(ctx)
  if ctx.layout.commits_winnr and vim.api.nvim_win_is_valid(ctx.layout.commits_winnr) then
    commits_view.render_commits(ctx)
    vim.api.nvim_set_current_win(ctx.layout.commits_winnr)
  end
end

---Toggle filetree panel visibility
---@param ctx                            era.m.diffview.view.commits.IContext
function M.toggle_filetree(ctx)
  ctx.layout = commits_view.toggle_filetree(ctx)
  if ctx.layout.filetree_winnr and vim.api.nvim_win_is_valid(ctx.layout.filetree_winnr) then
    commits_view.render_filetree(ctx)
    vim.api.nvim_set_current_win(ctx.layout.filetree_winnr)
  end
end

----------------------------------------------------------------------------------------------------
-- Fold actions (for sbs windows)
----------------------------------------------------------------------------------------------------

---@type table<string, string>
local FOLD_ACTIONS = {
  toggle = "za",
  open = "zo",
  close = "zc",
}

---Execute fold action
---@param action                         "toggle"|"open"|"close"
local function execute_fold(action)
  local cmd = FOLD_ACTIONS[action]
  if cmd then
    vim.cmd("normal! " .. cmd)
  end
end

---Toggle fold at cursor
---@param _                             era.m.diffview.view.commits.IContext
function M.toggle_fold(_)
  execute_fold("toggle")
end

---Open fold at cursor
---@param _                             era.m.diffview.view.commits.IContext
function M.open_fold(_)
  execute_fold("open")
end

---Close fold at cursor
---@param _                             era.m.diffview.view.commits.IContext
function M.close_fold(_)
  execute_fold("close")
end

---@param ctx                            era.m.diffview.view.commits.IContext
---@param fold_unchanged                 boolean
local function set_fold_unchanged(ctx, fold_unchanged)
  ctx.state:set_fold_unchanged(fold_unchanged)
  local lyt = ctx.layout
  pane_sbs.apply_fold_unchanged_pair(lyt.sbs_left_winnr, lyt.sbs_right_winnr, fold_unchanged)
end

---Open all diff folds in the current view.
---@param ctx                            era.m.diffview.view.commits.IContext
function M.open_all_folds(ctx)
  set_fold_unchanged(ctx, false)
end

---Close all diff folds in the current view.
---@param ctx                            era.m.diffview.view.commits.IContext
function M.close_all_folds(ctx)
  set_fold_unchanged(ctx, true)
end

----------------------------------------------------------------------------------------------------
-- SBS panel expand/collapse actions
----------------------------------------------------------------------------------------------------

---Toggle commit expand from sbs window
---@param ctx                           era.m.diffview.view.commits.IContext
---@return nil
function M.sbs_toggle_expand(ctx)
  local current = ctx.state:get_current_commit()
  if not current then
    return
  end

  local is_expanded = ctx.state:is_commit_expanded(current.hash)
  if is_expanded then
    ctx.state:toggle_commit_expanded(current.hash)
  else
    stl.async.run(function()
      M.__expand_commit__(ctx, current)
    end)
  end
end

---Expand commit from sbs window
---@param ctx                            era.m.diffview.view.commits.IContext
function M.sbs_expand(ctx)
  local current = ctx.state:get_current_commit()
  if not current then
    return
  end

  if not ctx.state:is_commit_expanded(current.hash) then
    stl.async.run(function()
      M.__expand_commit__(ctx, current)
    end)
  end
end

---Collapse commit from sbs window
---@param ctx                           era.m.diffview.view.commits.IContext
---@return nil
function M.sbs_collapse(ctx)
  local current = ctx.state:get_current_commit()
  if not current then
    return
  end

  if ctx.state:is_commit_expanded(current.hash) then
    ctx.state:toggle_commit_expanded(current.hash)
  end
end

---Expand all commits from sbs window
---@param ctx                            era.m.diffview.view.commits.IContext
function M.sbs_expand_all(ctx)
  M.expand_all(ctx)
end

---Collapse all commits from sbs window
---@param ctx                            era.m.diffview.view.commits.IContext
function M.sbs_collapse_all(ctx)
  M.collapse_all(ctx)
end

----------------------------------------------------------------------------------------------------
-- Flag toggles
----------------------------------------------------------------------------------------------------

---Toggle viewtype (tree/list) for commits pane
---@param ctx                            era.m.diffview.view.commits.IContext
function M.toggle_viewtype(ctx)
  local current = dot.context.diffview.flag_panel_viewtype:snapshot() ---@type stl.m.diffview.PanelViewTypeEnum
  local next_viewtype = current == "tree" and "list" or "tree" ---@type stl.m.diffview.PanelViewTypeEnum
  dot.context.diffview.flag_panel_viewtype:next(next_viewtype)
  commits_view.render_commits(ctx)
end

---Toggle compact directory paths
---@param ctx                            era.m.diffview.view.commits.IContext
function M.toggle_foldempty(ctx)
  local current = dot.context.diffview.flag_foldempty:snapshot() ---@type boolean
  dot.context.diffview.flag_foldempty:next(not current)
  commits_view.render_commits(ctx)
end

---Toggle the persisted default diff fold policy and apply it to this view.
---@param ctx                            era.m.diffview.view.commits.IContext
function M.toggle_default_folds(ctx)
  local current = dot.context.diffview.flag_fold_unchanges:snapshot() ---@type boolean
  local fold_unchanged = not current
  dot.context.diffview.flag_fold_unchanges:next(fold_unchanged)
  set_fold_unchanged(ctx, fold_unchanged)
  dot.state.status.dirtier_tabline:mark_dirty()
end

---Switch to specific layout directly
---@param ctx                            era.m.diffview.view.commits.IContext
---@param layout_type                    integer                         1-5
function M.switch_to_layout(ctx, layout_type)
  if layout_type < 1 or layout_type > 5 then
    return
  end

  local current_layout_type = ctx.layout.layout_type or 1
  if current_layout_type == layout_type then
    return
  end

  -- Save to context
  dot.context.diffview.commits_layout:next(layout_type)

  -- Switch layout
  local new_lyt = commits_view.switch_layout(ctx.layout, layout_type)
  ctx.layout = new_lyt

  ctx:setup_keymaps()

  -- Re-render and focus
  commits_view.render_commits(ctx)

  -- For layout 5 (commits_filetree), load files if needed and render filetree
  if new_lyt.filetree_bufnr then
    local current_commit = ctx.state:get_current_commit()

    -- If no current_commit, use the item in the displayed Frame.
    if not current_commit and new_lyt.commits_bufnr and vim.api.nvim_buf_is_valid(new_lyt.commits_bufnr) then
      -- Get cursor position in commits window, or default to line 1
      local lnum = 1 ---@type integer
      if new_lyt.commits_winnr and vim.api.nvim_win_is_valid(new_lyt.commits_winnr) then
        lnum = vim.api.nvim_win_get_cursor(new_lyt.commits_winnr)[1]
      end

      local item = pane_commits.get_item_at_line(new_lyt.commits_bufnr, lnum)
      if item and item.commit then
        -- Resolve against the authoritative state snapshot.
        local commits = ctx.state:get_commits()
        for _, c in ipairs(commits) do
          if c.hash == item.commit.hash then
            current_commit = c
            ctx.state:set_current_commit(current_commit)
            update_lnum_present(ctx, current_commit.hash)
            break
          end
        end
      end
    end

    if current_commit and not current_commit.files then
      -- Load files asynchronously then render filetree
      stl.async.run(function()
        M.__load_commit_files_and_render_filetree__(ctx, current_commit)
      end)
    else
      commits_view.render_filetree(ctx)
    end
  end

  if new_lyt.commits_winnr and vim.api.nvim_win_is_valid(new_lyt.commits_winnr) then
    commits_view.focus_commits(ctx.layout)
  end

  -- Update tabline
  dot.state.status.dirtier_tabline:mark_dirty()
end

---Cycle layout (1 -> 2 -> 3 -> 4 -> 5 -> 1)
---@param ctx                            era.m.diffview.view.commits.IContext
function M.cycle_layout(ctx)
  local current_layout_type = ctx.layout.layout_type or 1 ---@type integer
  local next_layout_type = (current_layout_type % 5) + 1 ---@type integer

  -- Save to context
  dot.context.diffview.commits_layout:next(next_layout_type)

  -- Switch layout
  local new_lyt = commits_view.switch_layout(ctx.layout, next_layout_type)

  ctx.layout = new_lyt

  ctx:setup_keymaps()

  -- Re-render and focus
  commits_view.render_commits(ctx)

  -- For layout 5 (commits_filetree), load files if needed and render filetree
  if new_lyt.filetree_bufnr then
    local current_commit = ctx.state:get_current_commit()

    -- If no current_commit, use the item in the displayed Frame.
    if not current_commit and new_lyt.commits_bufnr and vim.api.nvim_buf_is_valid(new_lyt.commits_bufnr) then
      -- Get cursor position in commits window, or default to line 1
      local lnum = 1 ---@type integer
      if new_lyt.commits_winnr and vim.api.nvim_win_is_valid(new_lyt.commits_winnr) then
        lnum = vim.api.nvim_win_get_cursor(new_lyt.commits_winnr)[1]
      end

      local item = pane_commits.get_item_at_line(new_lyt.commits_bufnr, lnum)

      if item and item.commit then
        -- Resolve against the authoritative state snapshot.
        local commits = ctx.state:get_commits()
        for _, c in ipairs(commits) do
          if c.hash == item.commit.hash then
            current_commit = c
            ctx.state:set_current_commit(current_commit)
            update_lnum_present(ctx, current_commit.hash)
            break
          end
        end
      end
    end

    if current_commit and not current_commit.files then
      -- Load files asynchronously then render filetree
      stl.async.run(function()
        M.__load_commit_files_and_render_filetree__(ctx, current_commit)
      end)
    else
      commits_view.render_filetree(ctx)
    end
  end

  if new_lyt.commits_winnr and vim.api.nvim_win_is_valid(new_lyt.commits_winnr) then
    commits_view.focus_commits(ctx.layout)
  end

  -- Update tabline
  dot.state.status.dirtier_tabline:mark_dirty()
end

---Previous layout (5 -> 4 -> 3 -> 2 -> 1 -> 5)
---@param ctx                            era.m.diffview.view.commits.IContext
function M.prev_layout(ctx)
  local current_layout_type = ctx.layout.layout_type or 1 ---@type integer
  local prev_layout_type = ((current_layout_type - 2) % 5) + 1 ---@type integer

  -- Save to context
  dot.context.diffview.commits_layout:next(prev_layout_type)

  -- Switch layout
  local new_lyt = commits_view.switch_layout(ctx.layout, prev_layout_type)

  ctx.layout = new_lyt

  ctx:setup_keymaps()

  -- Re-render and focus
  commits_view.render_commits(ctx)

  -- For layout 5 (commits_filetree), load files if needed and render filetree
  if new_lyt.filetree_bufnr then
    local current_commit = ctx.state:get_current_commit()

    -- If no current_commit, use the item in the displayed Frame.
    if not current_commit and new_lyt.commits_bufnr and vim.api.nvim_buf_is_valid(new_lyt.commits_bufnr) then
      -- Get cursor position in commits window, or default to line 1
      local lnum = 1 ---@type integer
      if new_lyt.commits_winnr and vim.api.nvim_win_is_valid(new_lyt.commits_winnr) then
        lnum = vim.api.nvim_win_get_cursor(new_lyt.commits_winnr)[1]
      end

      local item = pane_commits.get_item_at_line(new_lyt.commits_bufnr, lnum)

      if item and item.commit then
        -- Resolve against the authoritative state snapshot.
        local commits = ctx.state:get_commits()
        for _, c in ipairs(commits) do
          if c.hash == item.commit.hash then
            current_commit = c
            ctx.state:set_current_commit(current_commit)
            update_lnum_present(ctx, current_commit.hash)
            break
          end
        end
      end
    end

    if current_commit and not current_commit.files then
      -- Load files asynchronously then render filetree
      stl.async.run(function()
        M.__load_commit_files_and_render_filetree__(ctx, current_commit)
      end)
    else
      commits_view.render_filetree(ctx)
    end
  end

  if new_lyt.commits_winnr and vim.api.nvim_win_is_valid(new_lyt.commits_winnr) then
    commits_view.focus_commits(ctx.layout)
  end

  -- Update tabline
  dot.state.status.dirtier_tabline:mark_dirty()
end

----------------------------------------------------------------------------------------------------
-- File operations
----------------------------------------------------------------------------------------------------

---Open file in previous/existing tab (keeps diffview open)
---@param ctx                            era.m.diffview.view.commits.IContext
function M.goto_file(ctx)
  local entry = ctx.state:get_current_entry()
  if not entry then
    return
  end

  local filepath = dot.path.join(dot.path.workspace(), entry.filepath)
  if not vim.uv.fs_stat(filepath) then
    stl.reporter.warn({
      from = __module_name__,
      subject = "goto_file",
      message = "File does not exist: " .. entry.filepath,
    })
    return
  end

  -- Find a non-diffview tab to open the file in
  local target_tabnr = nil ---@type integer|nil
  local current_tabnr = vim.api.nvim_get_current_tabpage()

  for _, tabnr in ipairs(vim.api.nvim_list_tabpages()) do
    if tabnr ~= current_tabnr then
      local tabtype = vim.t[tabnr].tabtype
      if not tabtype or tabtype == stl.e.TabTypeEnum.NORMAL then
        target_tabnr = tabnr
        break
      end
    end
  end

  if target_tabnr then
    -- Switch to existing tab and open file
    vim.api.nvim_set_current_tabpage(target_tabnr)
    vim.cmd.edit({ filepath, magic = { file = false } })
  else
    -- No suitable tab exists, create new tab
    vim.cmd.tabnew({ filepath, magic = { file = false } })
    local tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
    vim.t[tabnr].tabtype = stl.e.TabTypeEnum.NORMAL
  end
end

---Open file in new tab (keeps diffview open)
---@param ctx                            era.m.diffview.view.commits.IContext
function M.goto_file_tab(ctx)
  local entry = ctx.state:get_current_entry()
  if not entry then
    return
  end

  local filepath = dot.path.join(dot.path.workspace(), entry.filepath)
  if not vim.uv.fs_stat(filepath) then
    stl.reporter.warn({
      from = __module_name__,
      subject = "goto_file_tab",
      message = "File does not exist: " .. entry.filepath,
    })
    return
  end

  -- Create new tab with file
  vim.cmd.tabnew({ filepath, magic = { file = false } })
  local tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  vim.t[tabnr].tabtype = stl.e.TabTypeEnum.NORMAL
end

----------------------------------------------------------------------------------------------------
-- Lifecycle actions
----------------------------------------------------------------------------------------------------

---Refresh the view
---@async
---@param ctx                            era.m.diffview.view.commits.IContext
---@param token                          ?stl.c.CancellationToken
---@return boolean
function M.refresh(ctx, token)
  local generation = ctx.state:begin_content_request()
  if generation == nil then
    return false
  end
  ctx.state:reset_commits_page()
  local path_filter = ctx.state:get_path_filter()

  -- Fetch total count first
  local total = data.fetch_log_count(path_filter, token)

  if (token and token:is_cancelled()) or not ctx.state:owns_content_request(generation) then
    return false
  end

  local commits = data.fetch_log_page(1, config.COMMITS_PER_PAGE, path_filter, token)
  return M.apply_page(ctx, 1, commits, generation, token, total)
end

---Shows `commits` as page `page` of the log while request `generation` owns the view. A `total` starts a new log
---of that size, collapsing every commit.
---@async
---@param ctx                            era.m.diffview.view.commits.IContext
---@param page                           integer
---@param commits                        era.m.diffview.ICommit[]
---@param generation                     integer
---@param token                          ?stl.c.CancellationToken
---@param total                          ?integer
---@return boolean applied
function M.apply_page(ctx, page, commits, generation, token, total)
  if (token and token:is_cancelled()) or not ctx.state:owns_content_request(generation) then
    return false
  end

  stl.async.scheduler()
  if not ctx.state:owns_content_request(generation) then
    return false
  end
  if total then
    ctx.state:set_commits_total(total)
    ctx.state:collapse_all()
  end
  ctx.state:set_commits_page(page)
  ctx.state:set_commits(commits)
  commits_view.render_commits(ctx)

  -- Update tabline
  dot.state.status.dirtier_tabline:mark_dirty()
  return true
end

---Close the diffview
---@param ctx                            era.m.diffview.view.commits.IContext
function M.close(ctx)
  ctx:close()
end

----------------------------------------------------------------------------------------------------
-- Help action
----------------------------------------------------------------------------------------------------

---Shows the keymap help of the pane the key is pressed in, with the keys every pane shares; a side-by-side buffer, which
---other views may share, lists only the keys this view handles.
function M.show_help()
  local bufnr = vim.api.nvim_get_current_buf() ---@type integer
  era.view.Keysheet
    .for_buffer({ bufnr = bufnr, title = "Diffview Commits Keybindings", in_effect = sbs_keymap.in_effect })
    :open()
end

----------------------------------------------------------------------------------------------------
-- Protected helpers
----------------------------------------------------------------------------------------------------

---Expand commit and load its files
---@async
---@param ctx                           era.m.diffview.view.commits.IContext
---@param commit                        era.m.diffview.ICommit
---@param token                         ?stl.c.CancellationToken
---@return nil
function M.__expand_commit__(ctx, commit, token)
  local generation = ctx.state:content_generation()
  ctx.state:materialization():run(function()
    if not ctx.state:owns_content_request(generation) then
      return
    end
    local actual_commit = find_commit_in_state(ctx, commit.hash)
    if not actual_commit then
      return
    end
    if not actual_commit.files then
      actual_commit.files = data.fetch_commit_files(actual_commit.hash, token)
    end
    stl.async.scheduler()
    if not ctx.state:owns_content_request(generation) or token and token:is_cancelled() then
      return
    end
    local owner = ctx.state:get_tree("commits")
    local record = owner:frame() and owner:data("commit:" .. actual_commit.hash)
    local producer = owner.source:get("commit:" .. actual_commit.hash)
    if not record or not record.files_loaded or not producer or not producer.files_loaded or not owner:is_current() then
      local future = commits_view.render_commits(ctx, { [actual_commit.hash] = true })
      if future then
        future:await()
      end
    end
    if ctx.state:owns_content_request(generation) and find_commit_in_state(ctx, actual_commit.hash) then
      ctx.state:materialization():restore(owner, actual_commit.hash)
      ctx.state:expand_commit(actual_commit.hash)
      owner:ready():await()
    end
  end, commit.hash)
end

---Load commit files and render filetree (for layout 5)
---@async
---@param ctx                           era.m.diffview.view.commits.IContext
---@param commit                        era.m.diffview.ICommit
---@param token                         ?stl.c.CancellationToken
---@return nil
function M.__load_commit_files_and_render_filetree__(ctx, commit, token)
  local actual_commit = find_commit_in_state(ctx, commit.hash)
  if not actual_commit then
    return
  end

  if actual_commit.files then
    stl.async.scheduler()
    commits_view.render_filetree(ctx)
    return
  end

  local files = data.fetch_commit_files(actual_commit.hash, token)
  if token and token:is_cancelled() then
    return
  end

  stl.async.scheduler()
  actual_commit.files = files
  commits_view.render_filetree(ctx)
end

---Open target file diff directly (for file history mode)
---@param ctx                           era.m.diffview.view.commits.IContext
---@param commit                        era.m.diffview.ICommit
---@param path_filter                   string
---@return nil
function M.__open_target_file_diff__(ctx, commit, path_filter)
  local actual_commit = find_commit_in_state(ctx, commit.hash)
  if not actual_commit then
    return
  end

  ctx.state:set_current_commit(actual_commit)
  update_lnum_present(ctx, actual_commit.hash)
  dot.state.status.dirtier_tabline:mark_dirty()

  stl.async.run(function()
    local loaded = false
    if not actual_commit.files then
      actual_commit.files = data.fetch_commit_files(actual_commit.hash)
      loaded = true
    end
    stl.async.scheduler()
    if loaded then
      commits_view.render_commits(ctx)
    end

    -- A commit before a rename has the file under its old name, which the log recorded while following it.
    local filepath = actual_commit.filepath or path_filter ---@type string
    local target_entry = nil ---@type era.m.diffview.IFileEntry|nil
    for _, entry in ipairs(actual_commit.files or {}) do
      if entry.filepath == filepath then
        target_entry = entry
        break
      end
    end

    if not target_entry then
      stl.reporter.warn({
        from = __module_name__,
        subject = "__open_target_file_diff__",
        message = string.format("File not found in commit: %s", filepath),
      })
      return
    end

    ctx.state:set_current_entry(target_entry)
    commits_view.open_entry(ctx, actual_commit, target_entry)
  end)
end

---Select commit and render filetree (for layout 5)
---@param ctx                            era.m.diffview.view.commits.IContext
---@param commit                         era.m.diffview.ICommit
function M.__select_commit_for_filetree__(ctx, commit)
  local actual_commit = find_commit_in_state(ctx, commit.hash)
  if not actual_commit then
    return
  end

  ctx.state:set_current_commit(actual_commit)
  update_lnum_present(ctx, actual_commit.hash)
  dot.state.status.dirtier_tabline:mark_dirty()

  if not actual_commit.files then
    stl.async.run(function()
      M.__load_commit_files_and_render_filetree__(ctx, actual_commit)
    end)
  else
    commits_view.render_filetree(ctx)
  end
end

---Loads page `page` of the log for request `generation`.
---@async
---@param ctx                            era.m.diffview.view.commits.IContext
---@param page                           integer
---@param generation                     integer
---@param token                          ?stl.c.CancellationToken
---@return nil
function M.__refresh_page__(ctx, page, generation, token)
  local commits = data.fetch_log_page(page, config.COMMITS_PER_PAGE, ctx.state:get_path_filter(), token)
  M.apply_page(ctx, page, commits, generation, token)
end

---Update cursor in commits pane to match commit hash
---@param ctx                            era.m.diffview.view.commits.IContext
---@param hash                           string
---@param filepath                       string|nil
function M.__update_commits_cursor__(ctx, hash, filepath)
  local lyt = ctx.layout

  if not lyt.commits_bufnr or not vim.api.nvim_buf_is_valid(lyt.commits_bufnr) then
    return
  end

  local tree = ctx.state:get_tree("commits")
  local commit_key = "commit:" .. hash
  local key = filepath and require("era.m.diffview.pane.tree").key(commit_key, filepath, false) or commit_key
  tree:focus_key(key, commit_key)
end

---@class era.m.diffview.view.commits.ICommitPopupAnchor
---@field public row                    integer                         0-based editor screen row
---@field public col                    integer                         0-based editor screen column

---Show commit details in a floating popup near its trigger position.
---@param abbrev_hash                    string
---@param lines                          string[]
---@param anchor                         era.m.diffview.view.commits.ICommitPopupAnchor
function M.__show_commit_popup__(abbrev_hash, lines, anchor)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.api.nvim_set_option_value("bufhidden", "wipe", { buf = bufnr })
  vim.api.nvim_set_option_value("modifiable", false, { buf = bufnr })
  vim.api.nvim_set_option_value("filetype", "git", { buf = bufnr })

  local width = math.min(80, vim.o.columns - 4)
  local height = math.min(#lines + 2, vim.o.lines - 4)
  local row = anchor.row + 1 ---@type integer
  if row + height + 2 > vim.o.lines then
    row = anchor.row - height - 2
  end
  row = math.max(0, math.min(row, vim.o.lines - height - 2))

  local col = anchor.col + 2 ---@type integer
  if col + width + 2 > vim.o.columns then
    col = anchor.col - width - 2
  end
  col = math.max(0, math.min(col, vim.o.columns - width - 2))

  local winnr = vim.api.nvim_open_win(bufnr, true, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = height,
    border = "rounded",
    style = "minimal",
    title = string.format(" Commit: %s ", abbrev_hash),
    title_pos = "center",
  })

  vim.api.nvim_set_option_value("winblend", 0, { win = winnr, scope = "local" })
  vim.api.nvim_set_option_value("cursorline", true, { win = winnr, scope = "local" })
  vim.api.nvim_set_option_value("wrap", true, { win = winnr, scope = "local" })

  -- Close on q or Esc
  vim.keymap.set("n", "q", function()
    if vim.api.nvim_win_is_valid(winnr) then
      vim.api.nvim_win_close(winnr, true)
    end
  end, { buf = bufnr, nowait = true })
  vim.keymap.set("n", "<Esc>", function()
    if vim.api.nvim_win_is_valid(winnr) then
      vim.api.nvim_win_close(winnr, true)
    end
  end, { buf = bufnr, nowait = true })
end

return M

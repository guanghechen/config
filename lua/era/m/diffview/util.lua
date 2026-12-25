---@class era.m.diffview.util
local M = {}

----------------------------------------------------------------------------------------------------
-- Path utilities
----------------------------------------------------------------------------------------------------

---Resolve a Git relative path without treating a legal POSIX backslash as a separator.
---@param filepath                     string
---@return string
function M.workspace_path(filepath)
  local workspace = dot.path.workspace() ---@type string
  if stl.env.PATH_SEP == "\\" then return dot.path.join(workspace, filepath) end
  local prefix = workspace:sub(-1) == "/" and workspace or (workspace .. "/")
  return prefix .. filepath
end

---Get status highlight group
---@param status                       string
---@return string
function M.get_status_hlgroup(status)
  if status == "A" then
    return "m_dv_ft_status_add"
  elseif status == "D" then
    return "m_dv_ft_status_delete"
  elseif status == "M" or status == "T" then
    return "m_dv_ft_status_modify"
  elseif status == "R" or status == "C" then
    return "m_dv_ft_status_rename"
  elseif status == "U" then
    return "m_dv_ft_status_unmerged"
  elseif status == "?" then
    return "m_dv_ft_status_untracked"
  end
  return "m_dv_ft_filename"
end

----------------------------------------------------------------------------------------------------
-- Tab utilities
----------------------------------------------------------------------------------------------------

---Whether `bufnr` edits a file, as the working-tree side of a preview does: a buffer of the user's that previews only
---borrow, unlike the buffers Diffview owns.
---@param bufnr                        integer
---@return boolean
function M.is_worktree_buffer(bufnr)
  return vim.api.nvim_get_option_value("buftype", { buf = bufnr }) == ""
end

---Opens `filepath` in the first normal tab other than the current one, or in a new normal tab when `new_tab` is set
---or there is no such tab. The path is absolute: `:edit` would read a leading `+cmd` or `++opt` of a relative one.
---@param filepath                      string
---@param new_tab                       boolean
---@return nil
function M.open_file(filepath, new_tab)
  local current_tabnr = vim.api.nvim_get_current_tabpage() ---@type integer
  if not new_tab then
    for _, tabnr in ipairs(vim.api.nvim_list_tabpages()) do
      local tabtype = vim.t[tabnr].tabtype ---@type stl.e.TabTypeEnum|nil
      if tabnr ~= current_tabnr and (not tabtype or tabtype == stl.e.TabTypeEnum.NORMAL) then
        vim.api.nvim_set_current_tabpage(tabnr)
        -- Without `magic` the name is literal: Ex would expand `#`, `%` and `$NAME` in it.
        vim.cmd.edit({ filepath, magic = { file = false } })
        return
      end
    end
  end
  vim.cmd.tabnew({ filepath, magic = { file = false } })
  vim.t[vim.api.nvim_get_current_tabpage()].tabtype = stl.e.TabTypeEnum.NORMAL
end

----------------------------------------------------------------------------------------------------
-- Panel flags
----------------------------------------------------------------------------------------------------

---Flips a flag every list pane reads, the tree/list viewtype or compact directory paths, then renders the list panes
---of the tab of `ctx` and marks its tabline, which shows the flag, for a redraw.
---@param ctx                           era.m.diffview.view.workspace.IContext|era.m.diffview.view.commits.IContext
---@param name                          "viewtype"|"foldempty"
---@return nil
function M.toggle_panel_flag(ctx, name)
  if name == "viewtype" then
    local flag = dot.context.diffview.flag_panel_viewtype
    flag:next(flag:snapshot() == "tree" and "list" or "tree")
  else
    local flag = dot.context.diffview.flag_foldempty
    flag:next(not flag:snapshot())
  end
  ctx:render_panes()
  dot.state.status.dirtier_tabline:mark_dirty()
end

----------------------------------------------------------------------------------------------------
-- Git object utilities
----------------------------------------------------------------------------------------------------

---Generate git object path for staged file
---@param filepath                     string                          relative path
---@return string
function M.staged_object(filepath)
  return ":./" .. filepath
end

---Generate git object path for an unmerged index stage.
---@param filepath                     string
---@param stage                        1|2|3
---@return string
function M.index_stage_object(filepath, stage)
  return string.format(":%d:%s", stage, filepath)
end

---Generate git object path for HEAD version
---@param filepath                     string                          relative path
---@return string
function M.head_object(filepath)
  return "HEAD:" .. filepath
end

---Generate git object path for specific commit
---@param commit_hash                  string
---@param filepath                     string                          relative path
---@return string
function M.commit_object(commit_hash, filepath)
  return commit_hash .. ":" .. filepath
end

----------------------------------------------------------------------------------------------------
-- Buffer name utilities
----------------------------------------------------------------------------------------------------

---Generate buffer name for old version
---@param filepath                     string
---@param rev                          string                          revision (e.g., "HEAD", "index")
---@return string
function M.gen_old_bufname(filepath, rev)
  local workspace = dot.path.workspace()
  return string.format("diffview://%s/%s/%s", workspace, rev, filepath)
end

---Generate buffer name for new version (index)
---@param filepath                     string
---@return string
function M.gen_index_bufname(filepath)
  local workspace = dot.path.workspace()
  return string.format("diffview://%s/index/%s", workspace, filepath)
end

---Resolve an index buffer name to its working tree filepath.
---@param bufname                      string
---@return string|nil
function M.resolve_index_filepath(bufname)
  if bufname:sub(1, 9) ~= "diffview:" then return end

  local workspace = dot.path.workspace() ---@type string
  local index_path = workspace .. (workspace:sub(-1) == "/" and "" or "/") .. "index/" ---@type string
  local prefix = "diffview://" .. index_path ---@type string
  local normalized_prefix = prefix:gsub("^diffview://+", "diffview:/") ---@type string

  for _, candidate in ipairs({ prefix, normalized_prefix }) do
    if bufname:sub(1, #candidate) == candidate then
      local filepath = bufname:sub(#candidate + 1) ---@type string
      if filepath ~= "" then return M.workspace_path(filepath) end
    end
  end
end

----------------------------------------------------------------------------------------------------
-- Date formatting
----------------------------------------------------------------------------------------------------

---Format unix timestamp to relative time
---@param timestamp                    integer
---@return string
function M.format_relative_time(timestamp)
  local now = os.time()
  local diff = now - timestamp

  if diff < 60 then
    return "just now"
  elseif diff < 3600 then
    local mins = math.floor(diff / 60)
    return string.format("%d min%s ago", mins, mins == 1 and "" or "s")
  elseif diff < 86400 then
    local hours = math.floor(diff / 3600)
    return string.format("%d hour%s ago", hours, hours == 1 and "" or "s")
  elseif diff < 604800 then
    local days = math.floor(diff / 86400)
    return string.format("%d day%s ago", days, days == 1 and "" or "s")
  elseif diff < 2592000 then
    local weeks = math.floor(diff / 604800)
    return string.format("%d week%s ago", weeks, weeks == 1 and "" or "s")
  elseif diff < 31536000 then
    local months = math.floor(diff / 2592000)
    return string.format("%d month%s ago", months, months == 1 and "" or "s")
  else
    local years = math.floor(diff / 31536000)
    return string.format("%d year%s ago", years, years == 1 and "" or "s")
  end
end

return M

-- Polling fallback adapted from gitsigns.nvim (MIT); license in licenses/gitsigns.nvim.txt.

---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.m.git.watcher" ---@type string

local DEBOUNCE_MS = 150 ---@type integer
local INDEX_DEBOUNCE_MS = 100 ---@type integer
local POLL_INTERVAL_MS = 200 ---@type integer

---@class era.m.git.watcher
local M = {}

---@type uv.uv_fs_event_t|nil
local fs_watcher_dir = nil

---@type uv.uv_fs_event_t|nil
local fs_watcher_commondir = nil

---@type uv.uv_fs_event_t|nil
local fs_watcher_head_ref = nil

---@type uv.uv_timer_t|nil
local poll_timer = nil

---@type uv.uv_timer_t|nil
local debounce_timer = nil

---@type uv.uv_timer_t|nil
local index_debounce_timer = nil

---@type string|nil
local current_gitdir = nil

---@type string|nil
local current_commondir = nil

---@type string|nil
local current_head_ref = nil

---@type boolean
local pending_head_change = false

---@type boolean
local pending_branch_refresh = false

---@type boolean
local pending_status_change = false

---@type boolean
local pending_index_change = false

---@type string[]
local IGNORE_FILENAMES = {
  "COMMIT_EDITMSG",
  "MERGE_MSG",
  "ORIG_HEAD",
  "FETCH_HEAD",
  "REBASE_HEAD",
  "sequencer",
  "logs",
}

---@type string[]
local HEAD_CHANGE_FILENAMES = {
  "HEAD",
  "refs",
  "packed-refs",
}

---@type string[]
local BRANCH_REFRESH_FILENAMES = {
  "HEAD",
  "refs",
}

---@param filename                   string
---@return boolean
local function should_ignore(filename)
  for _, name in ipairs(IGNORE_FILENAMES) do
    if filename == name or vim.startswith(filename, name .. "/") then
      return true
    end
  end
  return false
end

---@param filename                   string
---@return boolean
local function is_head_change(filename)
  for _, name in ipairs(HEAD_CHANGE_FILENAMES) do
    if filename == name or vim.startswith(filename, name .. "/") then
      return true
    end
  end
  return false
end

---@param filename                   string
---@return boolean
local function should_refresh_branch(filename)
  for _, name in ipairs(BRANCH_REFRESH_FILENAMES) do
    if filename == name or vim.startswith(filename, name .. "/") then
      return true
    end
  end
  return false
end

local function refresh_branch()
  local r = era.m.git.buffer.get_repo()
  if not r then
    return
  end

  stl.async.run(function()
    local result = stl.git.info.get_abbrev_head(r.toplevel):await()
    if result then
      r.abbrev_head = result.abbrev_head
      era.m.git.state.o_branch:next(result.abbrev_head)
      era.m.git.user.refresh()
    end
  end)
end

local function trigger_gitdir_refresh()
  if not debounce_timer then
    debounce_timer = vim.uv.new_timer()
  end

  if not debounce_timer then
    return
  end

  debounce_timer:stop()
  debounce_timer:start(
    DEBOUNCE_MS,
    0,
    vim.schedule_wrap(function()
      local do_head = pending_head_change ---@type boolean
      local do_branch = pending_branch_refresh ---@type boolean
      local do_status = pending_status_change ---@type boolean

      pending_head_change = false
      pending_branch_refresh = false
      pending_status_change = false

      if do_branch then
        refresh_branch()
      end

      if do_head then
        era.m.git.buffer.invalidate_compare_text_all()
        era.m.git.blame.invalidate_all()
        era.m.git.ignore.clear()
        era.m.git.state.refresh()
      elseif do_status then
        era.m.git.buffer.mark_dirty_all()
        era.m.git.state.refresh()
      end
    end)
  )
end

local function trigger_index_refresh()
  if not index_debounce_timer then
    index_debounce_timer = vim.uv.new_timer()
  end

  if not index_debounce_timer then
    return
  end

  index_debounce_timer:stop()
  index_debounce_timer:start(
    INDEX_DEBOUNCE_MS,
    0,
    vim.schedule_wrap(function()
      if not pending_index_change then
        return
      end
      pending_index_change = false

      era.m.git.buffer.invalidate_index_all()
      era.m.git.blame.clear_failed() -- staging an untracked file makes blame valid w/o a changedtick bump
      era.m.git.state.refresh_index()
    end)
  )
end

---@param filename                   string
local function on_fs_event(filename)
  if should_ignore(filename) then
    return
  end

  if is_head_change(filename) then
    -- The debounced refresh clears ignore results once; every clear also makes the Explorer evaluate them again.
    pending_head_change = true
  else
    pending_status_change = true
  end

  if should_refresh_branch(filename) then
    pending_branch_refresh = true
  end

  trigger_gitdir_refresh()
end

local function on_index_event()
  pending_index_change = true
  trigger_index_refresh()
end

---@param handle                     uv.uv_fs_event_t|nil
---@return nil
local function close_watcher(handle)
  if handle and not handle:is_closing() then
    handle:stop()
    handle:close()
  end
end

---@param gitdir                     string
---@return string|nil
local function read_head_ref(gitdir)
  local fd = vim.uv.fs_open(gitdir .. "/HEAD", "r", 438)
  if not fd then
    return nil
  end

  local stat = vim.uv.fs_fstat(fd)
  local content = stat and vim.uv.fs_read(fd, stat.size, 0) or nil ---@type string|nil
  vim.uv.fs_close(fd)
  if not content then
    return nil
  end

  return content:match("^ref:%s*(refs/[^\r\n]+)")
end

---@param dirpath                    string
---@param root                       string
---@return string|nil
local function nearest_existing_dir(dirpath, root)
  local current = dirpath ---@type string
  while yoz.path.is_descendant(root, current) do
    local stat = vim.uv.fs_stat(current) ---@type uv.fs_stat.result|nil
    if stat and stat.type == "directory" then
      return current
    end
    if current == root then
      break
    end
    local parent = dot.path.dirname(current) ---@type string
    if parent == "" or parent == current then
      break
    end
    current = parent
  end
  return nil
end

---@return nil
local function start_polling()
  if poll_timer or not current_gitdir or not current_commondir then
    return
  end
  local gitdir, commondir = current_gitdir, current_commondir

  close_watcher(fs_watcher_dir)
  close_watcher(fs_watcher_commondir)
  close_watcher(fs_watcher_head_ref)
  fs_watcher_dir, fs_watcher_commondir, fs_watcher_head_ref = nil, nil, nil

  local timer = vim.uv.new_timer()
  if not timer then
    return
  end
  poll_timer = timer
  current_head_ref = read_head_ref(gitdir)
  local fingerprints = {} ---@type table<string, string|false>
  local pending = false ---@type boolean

  -- Poll logical files asynchronously: watching directory mtimes misses in-place ref/index writes.
  timer:start(0, POLL_INTERVAL_MS, function()
    if pending or poll_timer ~= timer then
      return
    end
    pending = true
    local targets = {
      { path = gitdir .. "/HEAD", index = false },
      { path = gitdir .. "/index", index = true },
      { path = commondir .. "/packed-refs", index = false },
      { path = commondir .. "/reftable/tables.list", index = false },
    }
    if current_head_ref then
      targets[#targets + 1] = { path = commondir .. "/" .. current_head_ref, index = false }
    end

    local remaining = #targets ---@type integer
    local head_changed, index_changed = false, false
    for _, target in ipairs(targets) do
      vim.uv.fs_stat(target.path, function(_, stat)
        if poll_timer ~= timer then
          return
        end
        local fingerprint = false ---@type string|false
        if stat then
          fingerprint = table.concat({
            stat.type,
            stat.dev,
            stat.ino,
            stat.size,
            stat.mtime.sec,
            stat.mtime.nsec,
            stat.ctime.sec,
            stat.ctime.nsec,
          }, ":")
        end
        if fingerprints[target.path] ~= fingerprint then
          if target.index then
            index_changed = true
          else
            head_changed = true
          end
          fingerprints[target.path] = fingerprint
        end
        remaining = remaining - 1
        if remaining == 0 then
          vim.schedule(function()
            if poll_timer ~= timer then
              return
            end
            pending = false
            if head_changed then
              local head_ref = read_head_ref(gitdir)
              if head_ref ~= current_head_ref then
                current_head_ref = head_ref
                fingerprints = {}
              end
              on_fs_event("HEAD")
            end
            if index_changed then
              on_index_event()
            end
          end)
        end
      end)
    end
  end)
end

---@param dirpath                       string
---@param callback                      fun(filename: string|nil): nil
---@return uv.uv_fs_event_t|nil
local function watch_directory(dirpath, callback)
  local handle = vim.uv.new_fs_event()
  if not handle then
    start_polling()
    return nil
  end
  local started = handle:start(dirpath, {}, function(err, filename)
    if handle:is_closing() then
      return
    end
    if err then
      start_polling()
      return
    end
    callback(filename)
  end)
  if started == nil then
    close_watcher(handle)
    start_polling()
    return nil
  end
  return handle
end

---@param force                         ?boolean
---@return nil
local function sync_head_ref_watcher(force)
  if not current_gitdir or not current_commondir then
    return
  end

  local head_ref = read_head_ref(current_gitdir) ---@type string|nil
  if poll_timer then
    current_head_ref = head_ref
    return
  end
  if not force and head_ref == current_head_ref and fs_watcher_head_ref then
    return
  end

  close_watcher(fs_watcher_head_ref)
  fs_watcher_head_ref = nil
  current_head_ref = head_ref
  if not head_ref then
    return
  end

  local refpath = dot.path.join(current_commondir, head_ref) ---@type string
  local watch_dir = nearest_existing_dir(dot.path.dirname(refpath), current_commondir) ---@type string|nil
  if not watch_dir then
    return
  end
  -- Other branches share the directory, as the worktrees of one user do. Only HEAD's ref counts, or while its
  -- directory is missing, the entry on the way to it; an event without a name may be either.
  local relpath = vim.startswith(refpath, watch_dir) and refpath:sub(#watch_dir + 2) or "" ---@type string
  local entry = relpath:match("^[^/\\]+") ---@type string|nil

  local handle ---@type uv.uv_fs_event_t|nil
  handle = watch_directory(watch_dir, function(filename)
    if fs_watcher_head_ref ~= handle or (filename ~= nil and entry ~= nil and filename ~= entry) then
      return
    end
    local ref = current_head_ref
    if ref then
      on_fs_event(ref)
    end
    vim.schedule(function()
      if fs_watcher_head_ref == handle then
        sync_head_ref_watcher(true)
      end
    end)
  end)
  fs_watcher_head_ref = handle
end

---@return nil
local function stop_watcher()
  if poll_timer and not poll_timer:is_closing() then
    poll_timer:stop()
    poll_timer:close()
  end
  poll_timer = nil

  if debounce_timer and not debounce_timer:is_closing() then
    debounce_timer:stop()
    debounce_timer:close()
    debounce_timer = nil
  end

  if index_debounce_timer and not index_debounce_timer:is_closing() then
    index_debounce_timer:stop()
    index_debounce_timer:close()
    index_debounce_timer = nil
  end

  close_watcher(fs_watcher_dir)
  fs_watcher_dir = nil

  close_watcher(fs_watcher_commondir)
  fs_watcher_commondir = nil

  close_watcher(fs_watcher_head_ref)
  fs_watcher_head_ref = nil

  current_gitdir = nil
  current_commondir = nil
  current_head_ref = nil
  pending_head_change = false
  pending_branch_refresh = false
  pending_status_change = false
  pending_index_change = false
end

---@param gitdir                        string
---@param commondir                     ?string
---@return nil
local function start_watcher(gitdir, commondir)
  commondir = commondir or gitdir
  if current_gitdir == gitdir and current_commondir == commondir then
    return
  end

  stop_watcher()
  current_gitdir = gitdir
  current_commondir = commondir

  fs_watcher_dir = watch_directory(gitdir, function(filename)
    if not filename then
      on_fs_event("HEAD")
      vim.schedule(function()
        sync_head_ref_watcher(true)
      end)
      return
    end
    if vim.startswith(filename, "index.lock") or vim.startswith(filename, ".watchman-cookie") then
      return
    end
    if filename == "index" then
      on_index_event()
      return
    end
    on_fs_event(filename)
    if filename == "HEAD" then
      vim.schedule(function()
        sync_head_ref_watcher(true)
      end)
    end
  end)
  if poll_timer then
    return
  end

  -- Linked worktrees keep shared ref storage and packed-refs in commondir.
  if commondir ~= gitdir then
    fs_watcher_commondir = watch_directory(commondir, function(filename)
      if not filename or filename == "packed-refs" or filename == "reftable" then
        on_fs_event(filename or "packed-refs")
      end
    end)
  end

  sync_head_ref_watcher(true)
end

local function init_watcher()
  if not dot.path.is_git_repo() then
    return
  end

  local workspace = dot.path.workspace() ---@type string
  stl.async.run(function()
    local r = era.m.git.repo.create(workspace):await()
    if r then
      era.m.git.state.o_branch:next(r.abbrev_head)
      era.m.git.user.refresh()
      M.update(r.gitdir, r.commondir)
      era.m.git.state.refresh():await()
    end
  end)
end

---@return nil
function M.dispose()
  stop_watcher()
end

---@return nil
function M.setup()
  local augroup = vim.api.nvim_create_augroup("DotModuleGitWatcher", { clear = true }) ---@type integer

  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = augroup,
    callback = function()
      M.dispose()
    end,
  })

  vim.schedule(init_watcher)
end

---@param gitdir                     ?string
---@param commondir                  ?string
---@return nil
function M.update(gitdir, commondir)
  if gitdir then
    start_watcher(gitdir, commondir)
  else
    stop_watcher()
  end
end

return M

local exec = require("stl.git.exec")

---@class stl.git.IGitInfo
---@field public branch                 ?string
---@field public commit                 ?string

---@class stl.git.IRepoInfo
---@field public abbrev_head            string
---@field public detached               boolean
---@field public gitdir                 string
---@field public toplevel               string

---@class stl.git.IBlobResult
---@field public bytes                  ?string
---@field public err                    ?string
---@field public missing                boolean
---@field public ok                     boolean

---@class stl.git.IObjectNameResult
---@field public err                    ?string
---@field public missing                boolean
---@field public object_name            ?string
---@field public ok                     boolean

---@class stl.git.IFileInfoResult
---@field public err                    ?string
---@field public info                   ?stl.git.IFileInfo
---@field public missing                boolean
---@field public ok                     boolean

---@class stl.git.IFileModeResult
---@field public err                    ?string
---@field public missing                boolean
---@field public mode_bits              ?string
---@field public ok                     boolean

---@class stl.git.info
local M = {}

----------------------------------------------------------------------------------------------------
-- Private (file reading helpers)
----------------------------------------------------------------------------------------------------

---@param path                          string
---@return string|nil
local function read_all(path)
  local f = io.open(yoz.canonical_path.to_os_path(path), "r")
  if not f then return nil end
  local content = f:read("*a") ---@type string
  f:close()
  return content
end

---@param path                          string
---@return string|nil
local function read_first_line(path)
  local f = io.open(yoz.canonical_path.to_os_path(path), "r")
  if not f then return nil end
  local line = f:read("*l") ---@type string|nil
  f:close()
  return line
end

----------------------------------------------------------------------------------------------------
-- Public (sync methods - file reading)
----------------------------------------------------------------------------------------------------

---Read HEAD reference
---@param repo                          string
---@return string|nil
function M.head(repo)
  return read_first_line(repo .. "/.git/HEAD")
end

---Read git ref (heads, remotes, tags)
---@param repo                          string
---@param ...                           string
---@return string|nil
function M.ref(repo, ...)
  local ref = table.concat({ ... }, "/") ---@type string
  return read_first_line(repo .. "/.git/refs/" .. ref) or M.packed_ref(repo, ref)
end

---Read from packed-refs file
---@param repo                          string
---@param ref                           string
---@return string|nil
function M.packed_ref(repo, ref)
  local content = read_all(repo .. "/.git/packed-refs")
  if not content then return nil end

  for line in content:gmatch("[^\n]+") do
    local commit, name = line:match("^(%x+) refs/(.*)$")
    if name == ref then return commit end
  end
  return nil
end

---Get current git info (branch and commit)
---@param repo                          string
---@return stl.git.IGitInfo|nil
function M.info(repo)
  local line = M.head(repo)
  if not line then return nil end

  local ref, branch = line:match("ref: refs/(heads/(.*))")
  if ref then
    return {
      branch = branch,
      commit = M.ref(repo, ref),
    }
  else
    return { commit = line }
  end
end

---Get commit for specific branch
---@param repo                          string
---@param branch                        string
---@param origin                        ?boolean
---@return string|nil
function M.get_commit(repo, branch, origin)
  if origin then
    return M.ref(repo, "remotes/origin", branch) or M.ref(repo, "heads", branch)
  else
    return M.ref(repo, "heads", branch)
  end
end

---Get current branch name
---@param repo                          string
---@return string|nil
function M.get_branch(repo)
  local line = M.head(repo)
  if line then return line:match("ref: refs/heads/(.*)") end
  return nil
end

---Compare two git info objects (by first 7 chars of commit)
---@param a                             stl.git.IGitInfo
---@param b                             stl.git.IGitInfo
---@return boolean
function M.eq(a, b)
  local ra = a.commit and a.commit:sub(1, 7) ---@type string|nil
  local rb = b.commit and b.commit:sub(1, 7) ---@type string|nil
  return ra == rb
end

----------------------------------------------------------------------------------------------------
-- Public (async methods - Future version)
----------------------------------------------------------------------------------------------------

local CANCELLED = "Operation cancelled" ---@type string

---@param message                       string
---@param result                        stl.git.exec.IResult
---@return string
local function git_error(message, result)
  local stderr = vim.trim(result.stderr) ---@type string
  if stderr ~= "" then return message .. ": " .. stderr end
  return string.format("%s (exit %s)", message, tostring(result.code))
end

---@param err                           ?string
---@return table
local function missing(err)
  return { ok = false, missing = true, err = err }
end

---@param err                           string
---@return table
local function failed(err)
  return { ok = false, missing = false, err = err }
end

---Runs one step of a query in `cwd`. A cancelled `token` ends the query there.
---@async
---@param cwd                           string
---@param args                          string[]
---@param token                         ?stl.c.CancellationToken
---@param opts                          ?stl.git.exec.IExecOpts
---@return stl.git.exec.IResult
local function git(cwd, args, token, opts)
  local options = opts or {} ---@type stl.git.exec.IExecOpts
  options.cwd = cwd
  local result = exec.exec(args, options, token):await() ---@type stl.git.exec.IResult
  if token and token:is_cancelled() then error(CANCELLED, 0) end
  return result
end

---Runs `body` as a query: a cancellation settles it at once as a failure that is not an absence.
---@param body                          async fun(): table
---@return stl.c.Future
local function query(body)
  return stl.async.run_future(function()
    local ok, result = pcall(body)
    if ok then return result end
    if stl.async.is_cancellation(result) then return failed(CANCELLED) end
    error(result, 0)
  end)
end

---@async
---@param cwd                           string
---@return string                       Empty when Git cannot name HEAD.
local function short_head(cwd)
  local result = git(cwd, { "rev-parse", "--short", "HEAD" })
  return result.code == 0 and vim.trim(result.lines[1] or "") or ""
end

---@param cwd                           string
---@param object                        string
---@param token                         ?stl.c.CancellationToken
---@return stl.c.Future                 Resolves with stl.git.IObjectNameResult
function M.get_object_name(cwd, object, token)
  return query(function()
    local result = git(cwd, { "rev-parse", "--verify", "--quiet", object }, token)
    if result.code == 1 then return missing("Git object does not exist: " .. object) end
    if result.code ~= 0 then return failed(git_error("Failed to resolve Git object " .. object, result)) end
    local object_name = vim.trim(result.lines[1] or "") ---@type string
    if object_name == "" then return failed("Git returned an empty object name: " .. object) end
    return { ok = true, missing = false, object_name = object_name }
  end)
end

---@param cwd                           string
---@param object                        string
---@param token                         ?stl.c.CancellationToken
---@return stl.c.Future                 Resolves with stl.git.IBlobResult
function M.get_show_blob(cwd, object, token)
  return query(function()
    local read = git(cwd, { "cat-file", "-p", object }, token, { raw = true })
    if read.code == 0 then return { ok = true, missing = false, bytes = read.lines[1] or "" } end

    -- The read failed; the object's parts tell an absence from a failure.
    local read_err = git_error("Failed to read Git object " .. object, read) ---@type string
    local index_stage, staged_path = object:match("^:(%d):(.*)$")
    local index_path = staged_path or object:match("^:(.*)$") ---@type string|nil
    if index_path then
      local args = index_stage and { "ls-files", "--stage", "-z", "--", index_path }
        or { "ls-files", "--error-unmatch", "--", index_path }
      local index = git(cwd, args, token, { raw = true })
      if index.code == 1 then return missing("Git index path does not exist: " .. index_path) end
      if index.code ~= 0 then return failed(git_error("Failed to inspect Git index path " .. index_path, index)) end
      if index_stage then
        for record in (index.lines[1] or ""):gmatch("([^%z]+)%z") do
          if record:match("^%d+%s+%x+%s+" .. index_stage .. "\t") then return failed(read_err) end
        end
        return missing(string.format("Git index stage %s path does not exist: %s", index_stage, index_path))
      end
      return failed(read_err)
    end

    local revision, relpath = object:match("^([^:]+):(.*)$")
    if not revision then return failed(read_err) end
    local tree = git(cwd, { "ls-tree", revision, "--", relpath }, token, { raw = true })
    if tree.code == 0 then
      if (tree.lines[1] or "") == "" then return missing("Git tree path does not exist: " .. object) end
      return failed(read_err)
    end
    local tree_err = git_error("Failed to inspect Git tree " .. revision, tree) ---@type string
    local verified = git(cwd, { "rev-parse", "--verify", "--quiet", revision }, token, { raw = true })
    if verified.code == 1 then return missing("Git revision does not exist: " .. revision) end
    if verified.code == 0 then return failed(tree_err) end
    return failed(git_error("Failed to inspect Git revision " .. revision, verified))
  end)
end

---@param cwd                           string
---@return stl.c.Future                 Resolves with { abbrev_head: string, detached: boolean }
function M.get_abbrev_head(cwd)
  return stl.async.run_future(function()
    local result = git(cwd, { "rev-parse", "--abbrev-ref", "HEAD" })
    if result.code ~= 0 then return { abbrev_head = "", detached = false } end
    local head = vim.trim(result.lines[1] or "") ---@type string
    if head ~= "HEAD" then return { abbrev_head = head, detached = false } end
    return { abbrev_head = short_head(cwd), detached = true }
  end)
end

---@param cwd                           string
---@param relpath                       string
---@param token                         ?stl.c.CancellationToken
---@return stl.c.Future                 Resolves with stl.git.IFileInfoResult
function M.get_file_info(cwd, relpath, token)
  return query(function()
    local result = git(cwd, { "ls-files", "--stage", "--", relpath }, token)
    if result.code ~= 0 then return failed(git_error("Failed to inspect Git index path " .. relpath, result)) end

    ---@type stl.git.IFileInfo
    local info = { has_conflicts = false, mode_bits = nil, object_name = nil, relpath = relpath }
    for _, line in ipairs(result.lines) do
      local mode, object, stage = line:match("^(%d+)%s+(%x+)%s+(%d)%s+")
      if stage == "0" then
        info.mode_bits, info.object_name = mode, object
      elseif stage then
        info.has_conflicts = true
      end
    end
    if not info.object_name and not info.has_conflicts then return missing() end
    return { ok = true, missing = false, info = info }
  end)
end

---@param cwd                           string
---@param relpath                       string
---@param token                         ?stl.c.CancellationToken
---@return stl.c.Future                 Resolves with stl.git.IFileModeResult
function M.get_head_file_mode(cwd, relpath, token)
  return query(function()
    local tree = git(cwd, { "ls-tree", "HEAD", "--", relpath }, token)
    if tree.code == 0 then
      local mode_bits = (tree.lines[1] or ""):match("^(%d+)") ---@type string|nil
      if mode_bits then return { ok = true, missing = false, mode_bits = mode_bits } end
      return missing()
    end
    local tree_err = git_error("Failed to inspect HEAD path " .. relpath, tree) ---@type string
    local head = git(cwd, { "rev-parse", "--verify", "--quiet", "HEAD" }, token, { raw = true })
    if head.code == 1 then return missing() end
    if head.code == 0 then return failed(tree_err) end
    return failed(git_error("Failed to inspect HEAD", head))
  end)
end

---@param cwd                           string
---@return stl.c.Future                 Resolves with ?stl.git.IRepoInfo
function M.get_repo_info(cwd)
  return stl.async.run_future(function()
    local args = { "rev-parse", "--show-toplevel", "--absolute-git-dir", "--abbrev-ref", "HEAD" }
    local result = git(cwd, args, nil, { keep_output = true })
    local lines = result.lines
    if (lines[1] or "") == "" or (lines[2] or "") == "" then return nil end

    local head = lines[3] or "" ---@type string
    ---@type stl.git.IRepoInfo
    local info = {
      abbrev_head = "",
      detached = false,
      gitdir = yoz.path.normalize(lines[2], true, stl.env.PATH_SEP),
      toplevel = yoz.path.normalize(lines[1], true, stl.env.PATH_SEP),
    }
    -- An unborn repository has valid paths but cannot resolve HEAD yet.
    if result.code ~= 0 then return head == "HEAD" and info or nil end
    if head == "" then return nil end
    if head == "HEAD" then
      info.abbrev_head, info.detached = short_head(info.toplevel), true
    else
      info.abbrev_head = head
    end
    return info
  end)
end

return M

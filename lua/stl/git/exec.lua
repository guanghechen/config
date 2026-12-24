---@class stl.git.exec
local M = {}

---@class stl.git.exec.IExecOpts
---@field public cwd                    string|nil
---@field public env                    table<string, string>|nil
---@field public raw                    boolean|nil                    preserve stdout bytes in lines[1]
---@field public stdin                  string|nil

---@class stl.git.exec.IResult
---@field public lines                  string[]
---@field public code                   integer                        128 + signal when a signal killed the process
---@field public signal                 integer
---@field public stderr                 string

---A process killed by a signal reports exit code 0 without having finished, so its run counts as a failure with the
---shell's code for it.
---@param obj                           vim.SystemCompleted
---@return integer
local function exit_code(obj)
  local signal = obj.signal or 0 ---@type integer
  return signal ~= 0 and 128 + signal or obj.code
end

---The command line that runs Git with `args`, in `cwd` when given. Every command takes its paths as literal pathspecs:
---as a glob, `a[1].txt` would also match `a1.txt`, so a stage, checkout or history of it would take in that file too.
---@param args                          string[]
---@param cwd                           string|nil
---@return string[]
function M.command(args, cwd)
  local cmd = { "git" }
  if cwd then
    cmd[#cmd + 1] = "-C"
    cmd[#cmd + 1] = yoz.canonical_path.to_os_path(cwd)
  end
  cmd[#cmd + 1] = "--literal-pathspecs"
  for _, arg in ipairs(args) do
    cmd[#cmd + 1] = arg
  end
  return cmd
end

---Execute git command asynchronously (async/await version).
---Returns stdout only on success, while always preserving the exit code and stderr.
---@param args                          string[]
---@param opts                          stl.git.exec.IExecOpts|nil
---@param token                         stl.c.CancellationToken|nil
---@return stl.c.Future                Resolves with stl.git.exec.IResult
function M.exec(args, opts, token)
  return stl.c.Future.new(function(resolve)
    if token and token:is_cancelled() then
      resolve({ lines = {}, code = -1, signal = 0, stderr = "" })
      return
    end

    local cmd = M.command(args, opts and opts.cwd)

    local raw = opts ~= nil and opts.raw == true
    local system_opts = {
      env = opts and opts.env or nil,
      stdin = opts and opts.stdin or nil,
      text = not raw,
    }
    local proc = vim.system(cmd, system_opts, function(obj)
      vim.schedule(function()
        if token and token:is_cancelled() then
          return
        end

        local code = exit_code(obj) ---@type integer
        local lines = {}
        if code == 0 and obj.stdout then
          if raw then
            lines = obj.stdout == "" and {} or { obj.stdout }
          else
            lines = vim.split(obj.stdout, "\n", { plain = true })
            if lines[#lines] == "" then
              lines[#lines] = nil
            end
          end
        end
        resolve({ lines = lines, code = code, signal = obj.signal or 0, stderr = obj.stderr or "" })
      end)
    end)

    if token then
      token:on_cancel(function()
        resolve({ lines = {}, code = -1, signal = 0, stderr = "Operation cancelled" })
        pcall(proc.kill, proc, 9)
      end)
    end
  end)
end

---Execute git command asynchronously with callback (for simple fire-and-forget operations).
---@param args                          string[]
---@param opts                          { cwd: string|nil, stdin: string|nil }|nil
---@param callback                      fun(lines: string[], code: integer, stderr: string): nil
function M.exec_async(args, opts, callback)
  local cmd = M.command(args, opts and opts.cwd)

  vim.system(cmd, { text = true, stdin = opts and opts.stdin or nil }, function(obj)
    vim.schedule(function()
      local code = exit_code(obj) ---@type integer
      local lines = {}
      if code == 0 and obj.stdout then
        lines = vim.split(obj.stdout, "\n", { plain = true })
        if lines[#lines] == "" then
          lines[#lines] = nil
        end
      end
      callback(lines, code, obj.stderr or "")
    end)
  end)
end

---Execute git command synchronously (for user-triggered actions where blocking is acceptable)
---@param args                          string[]
---@param opts                          { cwd: string|nil }|nil
---@return string[]
---@return integer
function M.exec_sync(args, opts)
  local cmd = M.command(args, opts and opts.cwd)

  local obj = vim.system(cmd, { text = true }):wait()
  local code = exit_code(obj) ---@type integer
  local lines = {}
  if code == 0 and obj.stdout then
    lines = vim.split(obj.stdout, "\n", { plain = true })
    if lines[#lines] == "" then
      lines[#lines] = nil
    end
  end
  return lines, code
end

return M

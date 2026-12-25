---@class stl.git.exec
local M = {}

---@class stl.git.exec.IExecOpts
---@field public cwd                    string|nil
---@field public env                    table<string, string>|nil
---@field public keep_output            boolean|nil                    keep stdout of a nonzero exit (not of a signal)
---@field public raw                    boolean|nil                    preserve stdout bytes in lines[1]
---@field public stdin                  string|nil

---The outcome of one Git run. `code` is the exit code, 128 + signal when a signal killed the process, or -1 when Git
---could not start or a token cancelled the run, with the reason as stderr.
---@class stl.git.exec.IResult
---@field public lines                  string[]
---@field public code                   integer
---@field public signal                 integer
---@field public stderr                 string

local CANCELLED = "Operation cancelled" ---@type string

---A process killed by a signal reports exit code 0 without having finished, so its run counts as a failure with the
---shell's code for it.
---@param obj                           vim.SystemCompleted
---@return integer
local function exit_code(obj)
  local signal = obj.signal or 0 ---@type integer
  return signal ~= 0 and 128 + signal or obj.code
end

---The result of a process that ran to an end. Stdout a signal cut short is never kept.
---@param obj                           vim.SystemCompleted
---@param opts                          stl.git.exec.IExecOpts
---@return stl.git.exec.IResult
local function completed(obj, opts)
  local code = exit_code(obj) ---@type integer
  local signal = obj.signal or 0 ---@type integer
  local lines = {} ---@type string[]
  if obj.stdout and (code == 0 or (opts.keep_output and signal == 0)) then
    if opts.raw then
      lines = obj.stdout == "" and {} or { obj.stdout }
    else
      lines = vim.split(obj.stdout, "\n", { plain = true })
      if lines[#lines] == "" then lines[#lines] = nil end
    end
  end
  return { lines = lines, code = code, signal = signal, stderr = obj.stderr or "" }
end

---The result of a run without an exit status: Git could not start, or a token cancelled it.
---@param reason                        string
---@return stl.git.exec.IResult
local function unfinished(reason)
  return { lines = {}, code = -1, signal = 0, stderr = reason }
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

---Runs Git once and settles once with its result. Only a Lua error rejects it, such as a command line that cannot be
---built, and leaves nothing on `token`. A process killed by a signal fails with 128 + signal, whatever it printed. Git
---that cannot start fails at once with code -1 and the reason as stderr. `token` settles a pending run at once with
---code -1 and "Operation cancelled", and kills the process. Stdout is kept on success, and with `keep_output` on a
---nonzero exit.
---@param args                          string[]
---@param opts                          stl.git.exec.IExecOpts|nil
---@param token                         stl.c.CancellationToken|nil
---@return stl.c.Future                 Resolves with stl.git.exec.IResult
function M.exec(args, opts, token)
  local options = opts or {} ---@type stl.git.exec.IExecOpts
  return stl.c.Future.new(function(resolve)
    -- Built before the token subscription: an error building it rejects the run and leaves nothing on the token.
    local command = M.command(args, options.cwd) ---@type string[]
    local settled = false ---@type boolean
    local subscription = nil ---@type stl.c.IUnsubscribable|nil
    local proc = nil ---@type vim.SystemObj|nil

    ---@param result                    stl.git.exec.IResult
    ---@return nil
    local function settle(result)
      if settled then return end
      settled = true
      -- A token outlives its runs: a callback left on it would pile up, and would signal a pid the system may have
      -- handed to another process by the time the token is cancelled.
      if subscription then subscription:unsubscribe() end
      resolve(result)
    end

    -- Subscribed before the spawn, so a run that settles at once leaves nothing on the token either, and a token
    -- cancelled already settles here without starting Git.
    if token then
      subscription = token:on_cancel(function()
        settle(unfinished(CANCELLED))
        -- From its exit on, the process no longer owns its pid.
        if proc and not proc:is_closing() then pcall(proc.kill, proc, 9) end
      end)
      if settled then return end
    end

    local spawned, spawn_result = pcall(
      vim.system,
      command,
      { env = options.env, stdin = options.stdin, text = not options.raw },
      function(obj)
        vim.schedule(function()
          settle(completed(obj, options))
        end)
      end
    )
    if not spawned then
      -- vim.system raises at level 1: the reason follows the position of the line that raised it.
      settle(unfinished((tostring(spawn_result):gsub("^.-:%d+: ", "", 1))))
      return
    end
    proc = spawn_result
  end)
end

---Callback form of `exec`.
---@param args                          string[]
---@param opts                          { cwd: string|nil, stdin: string|nil }|nil
---@param callback                      fun(lines: string[], code: integer, stderr: string): nil
---@return nil
function M.exec_async(args, opts, callback)
  M.exec(args, { cwd = opts and opts.cwd, stdin = opts and opts.stdin }):finally(function(resolved, result)
    -- Only a Lua error rejects `exec`; the callback still gets a failed run rather than missing fields.
    if not resolved then result = unfinished(tostring(result)) end
    callback(result.lines, result.code, result.stderr)
  end)
end

---Execute git command synchronously (for user-triggered actions where blocking is acceptable). Unlike `exec`, it raises
---the error of `vim.system` when Git cannot start.
---@param args                          string[]
---@param opts                          { cwd: string|nil }|nil
---@return string[]
---@return integer
function M.exec_sync(args, opts)
  local result = completed(vim.system(M.command(args, opts and opts.cwd), { text = true }):wait(), {})
  return result.lines, result.code
end

return M

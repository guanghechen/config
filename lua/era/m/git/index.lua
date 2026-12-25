local __module_name__ = "era.m.git.index" ---@type string

---@class era.m.git.index.ITask
---@field public reject                  fun(err: string): nil
---@field public resolve                 fun(result: any): nil
---@field public run                    stl.c.future.Executor

---@class era.m.git.index.IQueue
---@field public pending                 era.m.git.index.ITask[]
---@field public running                 boolean

---@class era.m.git.index
local M = {}

--- Git has one mutable index per worktree. Every in-process index mutation for
--- the same repository toplevel must run through this FIFO.
---@type table<string, era.m.git.index.IQueue>
local queues = {}

---@param toplevel                      string
---@param task                          stl.c.future.Executor
---@return stl.c.Future
function M.run(toplevel, task)
  return stl.c.Future.new(function(resolve, reject)
    local queue = queues[toplevel]
    if not queue then
      queue = { pending = {}, running = false }
      queues[toplevel] = queue
    end

    queue.pending[#queue.pending + 1] = { reject = reject, resolve = resolve, run = task }
    if queue.running then return end

    ---@return nil
    local function run_next()
      local next_task = table.remove(queue.pending, 1) ---@type era.m.git.index.ITask|nil
      if not next_task then
        queue.running = false
        if queues[toplevel] == queue then queues[toplevel] = nil end
        return
      end

      queue.running = true
      local settled = false ---@type boolean

      ---@param resolved                  boolean
      ---@param result                    any
      ---@return nil
      local function finish(resolved, result)
        if settled then return end
        settled = true
        if resolved then
          next_task.resolve(result)
        else
          next_task.reject(tostring(result))
        end
        run_next()
      end

      local ok, err = xpcall(function()
        next_task.run(function(result)
          finish(true, result)
        end, function(result)
          finish(false, result)
        end)
      end, debug.traceback)
      if not ok then finish(false, err) end
    end

    run_next()
  end)
end

---Moves `paths` between the index and HEAD with one Git command in the repository FIFO: "unstaged" stages them as the
---worktree holds them; "staged" resets them to HEAD, or drops their index entries before the first commit. Paths reach
---Git on stdin as NUL-delimited literal pathspecs, so neither their count nor their bytes meet argv. A Lua error fails
---the transfer with code -1 and its first line as stderr. The transfer queues itself, so a task running in the FIFO
---must not wait for it: each would wait for the other.
---@param toplevel                      string
---@param scope                         "staged"|"unstaged" The side the paths leave.
---@param paths                         string[] Repository-relative; duplicates are dropped.
---@return stl.c.Future                 Resolves with the stl.git.exec.IResult that decided the outcome; never rejects.
function M.transfer(toplevel, scope, paths)
  assert(scope == "staged" or scope == "unstaged", "invalid index transfer scope")
  local unique, seen = {}, {} ---@type string[], table<string, true>
  for _, path in ipairs(paths) do
    if not seen[path] then
      seen[path], unique[#unique + 1] = true, path
    end
  end
  local input = table.concat(unique, "\0") .. "\0"
  return M.run(toplevel, function(resolve)
    stl.async
      .run_future(function()
        local args = { "add" } ---@type string[]
        if scope == "staged" then
          local head = stl.git.exec
            .exec({ "rev-parse", "--verify", "--quiet", "HEAD^{commit}" }, { cwd = toplevel })
            :await()
          -- Exit 1 is an unborn HEAD; any other failure decides the transfer.
          if head.code ~= 0 and head.code ~= 1 then return head end
          args = head.code == 0 and { "reset", "HEAD" } or { "rm", "--cached", "-f" }
        end
        vim.list_extend(args, { "--pathspec-from-file=-", "--pathspec-file-nul" })
        return stl.git.exec.exec(args, { cwd = toplevel, stdin = input }):await()
      end)
      :finally(function(ok, result)
        -- Only a Lua error rejects the run; failing the transfer as Git does leaves callers one result to report. The
        -- report shows stderr, so the traceback that follows the first line stays out of it.
        resolve(ok and result or { lines = {}, code = -1, signal = 0, stderr = tostring(result):match("^[^\n]*") })
      end)
  end)
end

---Reports a failed file-level Git write, the same way for every caller: what it did, to which paths, and why in Git's
---words, or by the exit code or signal when Git printed nothing.
---@param operation                     string Such as "stage", "unstage" or "discard".
---@param paths                         string[] The repository-relative paths the user acted on; the first is named.
---@param result                        stl.git.exec.IResult
---@return nil
function M.report_failure(operation, paths, result)
  local target = string.format("`%s`", paths[1]) ---@type string
  if #paths > 1 then target = string.format("%s and %d more", target, #paths - 1) end
  local reason = vim.trim(result.stderr) ---@type string
  local message ---@type string
  if reason ~= "" then
    message = string.format("Failed to %s %s: %s", operation, target, reason)
  elseif result.signal ~= 0 then
    message = string.format("Failed to %s %s (signal %d)", operation, target, result.signal)
  else
    message = string.format("Failed to %s %s (exit %d)", operation, target, result.code)
  end
  stl.reporter.warn({ from = __module_name__, subject = operation, message = message })
end

return M

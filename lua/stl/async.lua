---@diagnostic disable-next-line: unused-local
local __module_name__ = "stl.async" ---@type string

---@class stl.async
---@field public scheduler              async fun()
local M = {}

local yield_marker = {}

----------------------------------------------------------------------------------------------------

---@param thread                      thread
---@param on_error                    fun(err: string)
---@param err                         any
---@return nil
local function report_error(thread, on_error, err)
  on_error(debug.traceback(thread, tostring(err)))
end

---@param thread                      thread
---@param on_complete                 fun(result: any)|nil
---@param on_error                    fun(err: string)
---@param ...                         any
local function resume(thread, on_complete, on_error, ...)
  ---@type [boolean, {}, string|fun(callback: fun(...))]
  local ret = { coroutine.resume(thread, ...) }
  local stat = ret[1]

  if not stat then
    report_error(thread, on_error, ret[2])
    return
  elseif coroutine.status(thread) == "dead" then
    if on_complete then
      on_complete(ret[2])
    end
    return
  end

  local marker, fn = ret[2], ret[3]

  if type(fn) ~= "function" then
    report_error(thread, on_error, "type error :: expected func")
    return
  elseif marker ~= yield_marker or not vim.is_callable(fn) then
    report_error(thread, on_error, "Unexpected coroutine.yield")
    return
  end

  local ok, perr = pcall(fn, function(...)
    resume(thread, on_complete, on_error, ...)
  end)
  if not ok then
    resume(thread, on_complete, on_error, perr)
  end
end

---@param err                         any
---@param ...                         any
---@return any ...
local function check(err, ...)
  if err then
    error(err, 0)
  end
  return ...
end

----------------------------------------------------------------------------------------------------

---Whether an error is a cancellation: a cancelled future or token ends what awaits it with one, as a newer request
---replacing an older one does.
---@param err                         any
---@return boolean
function M.is_cancellation(err)
  return vim.endswith(tostring(err):match("^[^\n]*"), "Operation cancelled")
end

---Executes an async function on its own. Nothing awaits it to see how it ends, so an error that ends it is reported,
---after an await as before one; a cancellation ends it quietly.
---@param async_fn                    async fun()
---@param ...                         any
function M.run(async_fn, ...)
  resume(coroutine.create(async_fn), nil, function(message)
    if not M.is_cancellation(message) then
      stl.reporter.error({ from = __module_name__, subject = "run", message = message })
    end
  end, ...)
end

---Execute an async function and settle a Future when its coroutine completes or fails.
---@param async_fn                    async fun(...): any
---@param ...                         any
---@return stl.c.Future
function M.run_future(async_fn, ...)
  local args = { ... }
  local argc = select("#", ...)
  ---@param resolve                     fun(result: any): nil
  ---@param reject                      fun(err: string): nil
  local function executor(resolve, reject)
    resume(coroutine.create(async_fn), resolve, reject, unpack(args, 1, argc))
  end
  return stl.c.Future.new(executor)
end

---@async
---@param argc                        integer|function
---@param func                        ?function
---@param ...                         any
---@return any ...
function M.await(argc, func, ...)
  if type(argc) == "function" then
    func = argc
    argc = 1
  end
  local nargs, args = select("#", ...), { ... }
  return check(coroutine.yield(yield_marker, function(callback)
    args[argc] = function(...)
      callback(nil, ...)
    end
    nargs = math.max(nargs, argc)
    return func(unpack(args, 1, nargs)) ---@diagnostic disable-line: need-check-nil
  end))
end

---Creates an async function with a callback style function.
---@param argc                        integer|function The number of arguments of func. Must be included.
---@param func                        ?function A callback style function to be converted. The last argument must be the callback.
---@return async fun(...): any
---@overload fun(func: function): async fun()
function M.wrap(argc, func)
  if type(argc) == "function" then
    func = argc
    argc = 1
  end
  assert(type(argc) == "number")
  assert(type(func) == "function")
  ---@async
  return function(...)
    return M.await(argc, func, ...)
  end
end

---An async function that when called will yield to the Neovim scheduler to be
---able to call the API.
M.scheduler = M.wrap(vim.schedule)

----------------------------------------------------------------------------------------------------
-- Future utilities
----------------------------------------------------------------------------------------------------

---Await all futures in parallel and return their results.
---All futures must complete successfully, or the first error is propagated.
---@async
---@param futures                       stl.c.Future[]
---@return any[]
function M.await_all(futures)
  local results = {} ---@type any[]
  for i, future in ipairs(futures) do
    results[i] = future:await()
  end
  return results
end

----------------------------------------------------------------------------------------------------

local TARGET_MIN_FPS = 120
local TARGET_FRAME_TIME_NS = 10 ^ 9 / TARGET_MIN_FPS

---Automatically yield an async thread after a certain amount of time.
---@async
---@param start_time                  integer
---@return integer new_start_time
function M.event_control(start_time)
  local duration = vim.uv.hrtime() - start_time
  if duration > TARGET_FRAME_TIME_NS then
    M.scheduler()
    return vim.uv.hrtime()
  end
  return start_time
end

---Async version of `ipairs` which internally calls async.event_control between
---iterations.
---@async
---@generic T
---@param a                           T[]
---@return fun(): integer, T
---@return any
---@return integer
function M.ipairs(a)
  local start_time = vim.uv.hrtime()

  ---@async
  ---@param i                         integer
  ---@return integer|nil
  ---@return any
  local function iter(_, i)
    start_time = M.event_control(start_time)
    i = i + 1
    local v = a[i]
    if v then
      return i, v
    end
  end

  return iter, a, 0
end

return M

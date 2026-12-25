local __module_name__ = "era.m.filetree.jobs" ---@type string

local Future = require("stl.c.future")
local Filetree = require("ux.filetree")
local paths = require("ux.filetree.path")
local buffers = require("era.m.filetree.buffers")
local active = {}
local info_sequence = 0 ---@type integer
local M = {}

---@param value                         any
---@return any
local function checked(value)
  if type(value) == "table" and value.kind == "Rejected" then
    error(type(value.error) == "table" and value.error.message or tostring(value.error), 0)
  end
  return value
end

---The text of `error` for a user: the message of a native error, without the Lua traceback that a failed coroutine or
---native call appends or the source position that `error` prepends.
---@param error                         any
---@return string
function M.message(error)
  local text = type(error) == "table" and tostring(error.message or vim.inspect(error)) or tostring(error)
  text = text:match("^(.-)\nstack traceback:") or text
  return (text:gsub("^[^\n]-%.lua:%d+: ", "", 1))
end

---@param error                         any
---@return nil
local function report(error)
  stl.reporter.error({ from = __module_name__, message = M.message(error) })
end

---Runs `fn` as `stl.async.run_future` does, failing with the message of its error as a user reads it.
---@param fn                            async fun(): any
---@return stl.c.Future
local function run_future(fn)
  return stl.async.run_future(fn):catch(function(failure)
    error(M.message(failure), 0)
  end)
end

---Checks a name typed to create or rename one entry: trimmed, it is neither empty nor `.` or `..`, and has no path
---separator or control character.
---@param input                         string
---@return string|nil                   The trimmed name, nil when it is invalid.
---@return string|nil                   Why the name is invalid.
function M.name(input)
  local name = vim.trim(input)
  if name == "" or name == "." or name == ".." then return nil, "Invalid name" end
  if name:find("[/\\%c]") then return nil, "Invalid name: path separator or control character is not allowed" end
  return name
end

---Reports a completed file operation with the path it produced, relative to the cwd that path inputs resolve against.
---@param operation                     string The operation of the Job, such as "create", "copy", "move" or "delete".
---@param path                          string Canonical path.
---@return nil
function M.report_success(operation, path)
  local cwd = paths.from_os(dot.path.cwd())
  stl.reporter.info({ from = __module_name__, message = operation .. ": " .. paths.relative(cwd, path) })
end

---@param path                          string
---@return stl.c.Future
function M.capture(path)
  return Filetree.open(paths.dirname(path)):map(checked):then_(function(data)
    return data:resolve(path):map(checked):map(function(resource)
      return { data = data, resource = resource }
    end)
  end)
end

---Shows the details of `target` in the file info view, as the Explorer's File Info does: nothing shows once the window
---the request was made from is left, even when the focus comes back, or once a newer request is made from any view.
---@param target                        string|yoz.ux.filetree.Resource The canonical path of the entry, or its Resource.
---@param data                          ?ux.filetree.Data The data of a Resource target.
---@return stl.c.Future
function M.show_info(target, data)
  local winnr = vim.api.nvim_get_current_win() ---@type integer
  info_sequence = info_sequence + 1
  local sequence, revoked = info_sequence, false
  local watch = vim.api.nvim_create_autocmd({ "WinLeave", "BufLeave" }, {
    buf = vim.api.nvim_get_current_buf(),
    once = true,
    callback = function()
      revoked = true
    end,
  })
  return run_future(function()
    local ok, value = pcall(function()
      local resource = target
      if type(target) == "string" then
        local captured = M.capture(target):await()
        data, resource = captured.data, captured.resource
      end
      ---@cast resource yoz.ux.filetree.Resource
      return { resource = resource, details = checked(assert(data):details(resource):await()) }
    end)
    pcall(vim.api.nvim_del_autocmd, watch)
    if revoked or sequence ~= info_sequence or vim.api.nvim_get_current_win() ~= winnr then return end
    if not ok then error(value, 0) end
    -- A picker result window keeps Insert mode when focused from its finder; the view takes its keys in Normal mode.
    if vim.api.nvim_get_mode().mode == "i" then vim.cmd("stopinsert") end
    local resource = value.resource
    require("era.view.fileinfo")
      .new({ filepath = resource:path(), kind = resource:info().kind, details = value.details })
      :open()
  end)
end

---Drives the started `job` of `data` to its end: answers its confirmations, synchronizes the editor for each result in
---bounded batches, and resolves once every result is delivered.
---@param data                          ux.filetree.Data
---@param job                           yoz.ux.filetree.Job
---@param operation                     string
---@param overwrite                     ?fun(confirmation: table): stl.c.Future
---@return stl.c.Future
local function drive(data, job, operation, overwrite)
  local future, resolve = Future.new_with_resolver()
  local work = { job = job, data = data, results = {}, operation = operation, report = report }
  active[job] = work
  ---@param status                      yoz.ux.filetree.IJobStatus
  ---@return nil
  local function update(status)
    if not active[job] then return end
    local confirmation = status.confirmation
    if confirmation and work.confirmation ~= confirmation.token then
      work.confirmation = confirmation.token
      local decision = confirmation.kind == "prepare_move" and buffers.prepare(job, confirmation)
        or overwrite and overwrite(confirmation)
        or Future.resolve(false)
      decision:finally(function(ok, proceed)
        if not ok then report(proceed) end
        local current = job:status().confirmation
        if current and current.token == confirmation.token then
          local confirmed, error = pcall(job.confirm, job, confirmation.token, ok and proceed == true)
          if not confirmed then report(error) end
        end
      end)
    end
    local last = math.min(status.results, #work.results + 128)
    if last > #work.results then
      for _, item in ipairs(job:results(#work.results + 1, last)) do
        ---@cast item era.m.filetree.IItemResult
        item.editor_error = buffers.sync(work, item)
        work.results[#work.results + 1] = item
      end
    end
    if #work.results < status.results then
      vim.schedule(function()
        update(job:status())
      end)
      return
    end
    if status.terminal then
      active[job] = nil
      local success = not status.cancelled and not status.error and #work.results > 0
      local failure = status.error and status.error.message
      for _, item in ipairs(work.results) do
        success = success and item.status == "success"
        if item.status == "failed" and not failure then
          failure = item.error and item.error.message or "File operation failed"
        end
      end
      if #work.results > 0 then require("era.m.git.state").refresh() end
      resolve({ status = status, items = work.results, success = success, error = failure })
    end
  end
  work.update = update
  data:track_job(job, update)
  return future
end

---@param data                          ux.filetree.Data
---@param plan                          ux.filetree.IOperationPlan|yoz.ux.filetree.ICreatePlan
---@param overwrite                     ?fun(confirmation: table): stl.c.Future
---@return stl.c.Future
function M.run(data, plan, overwrite)
  -- Only IOperationPlan carries kind. A plan native code refuses fails the Future, not its caller.
  local ok, job = pcall(function()
    return plan.kind and data:start_operation(plan --[[@as ux.filetree.IOperationPlan]])
      or data:start_create(plan --[[@as yoz.ux.filetree.ICreatePlan]])
  end)
  if not ok then return Future.reject(M.message(job)) end
  return drive(data, job, plan.kind or "create", overwrite)
end

---@param data                          ux.filetree.Data
---@param target                        yoz.ux.filetree.Resource
---@param path                          string Relative to target; another filesystem root stays absolute.
---@param directory                     boolean
---@return stl.c.Future
function M.create(data, target, path, directory)
  -- Parent components use the captured lineage, never a fresh binding of the same pathname.
  while path == ".." or path:sub(1, 3) == "../" do
    local source = target:source()
    local parent = source:node(target:node()).parent
    if not parent then return Future.reject("Creation path is outside the captured filesystem root") end
    target = data:inspect(source, parent)
    path = path == ".." and "." or path:sub(4)
  end
  if not yoz.canonical_path.is_absolute(path) then
    return M.run(data, { target = target, path = path, directory = directory })
  end
  -- A different volume is an explicit new target, resolved after the user supplies it.
  local names = { paths.basename(path) }
  ---@param parent                      string
  ---@return stl.c.Future
  local function resolve(parent)
    return data:resolve(parent):then_(function(value)
      if type(value) == "userdata" then
        local parts = {}
        for index = #names, 1, -1 do
          parts[#parts + 1] = names[index]
        end
        return M.run(data, { target = value, path = table.concat(parts, "/"), directory = directory })
      end
      local ancestor = paths.dirname(parent)
      if value.error.code ~= "NotFound" or ancestor == parent then return checked(value) end
      names[#names + 1] = paths.basename(parent)
      return resolve(ancestor)
    end)
  end
  return resolve(paths.dirname(path))
end

---Resolves the directory `path` that `source` is copied or moved into. Its missing components are created first, once
---their nearest existing ancestor passes the native transfer check; `start` starts that creation, as a Job of `data` by
---default. Nil when `cancelled` turns true or the creation is cancelled.
---@async
---@param data                          ux.filetree.Data
---@param path                          string
---@param source                        yoz.ux.filetree.Resource
---@param start                         ?fun(plan: yoz.ux.filetree.ICreatePlan): yoz.ux.filetree.Job
---@param cancelled                     ?fun(): boolean
---@return yoz.ux.filetree.Resource|nil
function M.target_directory(data, path, source, start, cancelled)
  cancelled = cancelled or function()
    return false
  end
  local ancestor, missing = path, {}
  while not cancelled() do
    local value = data:resolve(ancestor):await()
    if type(value) == "userdata" then
      if not value:info().directory then error("Target parent is not a directory: " .. ancestor, 0) end
      if #missing == 0 then return value end
      checked(data:check_transfer_target(source, value):await())
      if cancelled() then return nil end
      local names = {}
      for index = #missing, 1, -1 do
        names[#names + 1] = missing[index]
      end
      local plan = { target = value, path = table.concat(names, "/"), directory = true }
      local result = drive(data, start and start(plan) or data:start_create(plan), "create"):await()
      if result.error then error(result.error, 0) end
      if cancelled() or result.status.cancelled then return nil end
      return checked(data:resolve(path):await())
    end
    local parent = paths.dirname(ancestor)
    if parent == ancestor or value.error.code ~= "NotFound" then error(value.error.message, 0) end
    missing[#missing + 1], ancestor = paths.basename(ancestor), parent
  end
  return nil
end

---@param data                          ux.filetree.Data
---@param source                        yoz.ux.filetree.Resource
---@param path                          string Absolute; a terminal `.` or `..` stands for the directory it resolves to.
---@param overwrite                     ?fun(confirmation: table): stl.c.Future
---@param kind                          "copy"|"move"
---@return stl.c.Future
local function transfer(data, source, path, overwrite, kind)
  return run_future(function()
    local name = paths.basename(path)
    if name == "." or name == ".." then
      -- Terminal directory components resolve before the name is derived or any parent is created.
      path = checked(data:resolve(path):await()):path()
      name = paths.basename(path)
    end
    local target = M.target_directory(data, paths.dirname(path), source)
    if not target then return { status = { cancelled = true }, items = {}, success = false } end
    return M.run(data, {
      kind = kind,
      source = source:source(),
      nodes = { source:node() },
      target = target,
      name = name,
      prepare_move = kind == "move",
    }, overwrite):await()
  end)
end

---@param data                          ux.filetree.Data
---@param source                        yoz.ux.filetree.Resource
---@param path                          string
---@param overwrite                     ?fun(confirmation: table): stl.c.Future
---@return stl.c.Future
function M.copy(data, source, path, overwrite)
  return transfer(data, source, path, overwrite, "copy")
end

---@param data                          ux.filetree.Data
---@param source                        yoz.ux.filetree.Resource
---@param path                          string
---@param overwrite                     ?fun(confirmation: table): stl.c.Future
---@return stl.c.Future
function M.move(data, source, path, overwrite)
  return transfer(data, source, path, overwrite, "move")
end

---Renames `resource` to `name` within its parent directory, as the Explorer's rename does.
---@param data                          ux.filetree.Data
---@param resource                      yoz.ux.filetree.Resource
---@param name                          string One basename.
---@param overwrite                     ?fun(confirmation: table): stl.c.Future
---@return stl.c.Future
function M.rename(data, resource, name, overwrite)
  local source = resource:source()
  local parent = source:node(resource:node()).parent
  if not parent then return Future.reject("Rename source has no parent directory") end
  return M.run(data, {
    kind = "move",
    source = source,
    nodes = { resource:node() },
    target = data:inspect(source, parent),
    name = name,
    prepare_move = true,
  }, overwrite)
end

---Asks whether a transfer replaces an existing target, as the Explorer does.
---@param confirmation                  table
---@return stl.c.Future
function M.confirm_overwrite(confirmation)
  return Future.new(function(resolve)
    vim.ui.input({
      prompt = "Overwrite existing target?\nTarget: "
        .. string.format("%q", confirmation.target_label)
        .. "\nSource: "
        .. string.format("%q", confirmation.source_label),
      inputtype = "confirmation",
    }, function(answer)
      answer = answer and vim.trim(answer):lower()
      resolve(answer == "y" or answer == "yes")
    end)
  end)
end

---Asks where to copy the file or directory at `path` and copies it there, as the Explorer's copy to path does: the
---answer is relative to the cwd and defaults to a `-copy` name beside the source.
---@param path                          string Canonical path of the source.
---@param winnr                         ?integer The window whose cursor the prompt opens at.
---@return stl.c.Future                 The canonical path of the copy, or nil when nothing was copied.
function M.copy_to_path(path, winnr)
  return run_future(function()
    local captured = M.capture(path):await()
    local directory = captured.resource:info().directory
    local name = paths.basename(path)
    local extension = directory and "" or paths.extname(name)
    if #extension == #name then extension = "" end
    local default = path:sub(1, #path - #extension) .. "-copy" .. extension
    local cwd = paths.from_os(dot.path.cwd())
    local input = Future.new(function(resolve)
      ---@return nil
      local function ask()
        vim.ui.input({
          prompt = "Copy to: ",
          default = paths.relative(cwd, default),
          completion = "file",
          relative = "cursor",
        }, resolve)
      end
      if winnr and vim.api.nvim_win_is_valid(winnr) then
        vim.api.nvim_win_call(winnr, ask)
      else
        ask()
      end
    end):await()
    if not input or input == "" then return nil end
    local destination = paths.trim(paths.resolve(cwd, paths.from_os(input)))
    local result = M.copy(captured.data, captured.resource, destination, M.confirm_overwrite):await()
    if result.error then error(result.error, 0) end
    if not result.success then return nil end
    local item = result.items[#result.items]
    if item.sync_error then stl.reporter.warn({ from = __module_name__, message = item.sync_error.message }) end
    destination = item.target or destination
    M.report_success("copy", destination)
    return destination
  end)
end

---@return boolean
function M.pending()
  return next(active) ~= nil
end

---@return nil
function M.cancel_all()
  for job in pairs(active) do
    job:cancel()
  end
end

---@return nil
function M.poll()
  for job, work in pairs(active) do
    work.update(job:status())
  end
end

require("era.m.filetree.exit").setup(M)

return M

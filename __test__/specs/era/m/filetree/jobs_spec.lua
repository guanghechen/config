require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local Jobs = require("era.m.filetree.jobs")
local Future = require("stl.c.future")
local await = require("__test__.specs.ux.treeview._support.treeview").await

---@return table
---@return string
local function fixture()
  local directory = t:tempdir()
  vim.fn.mkdir(directory .. "/parent/root", "p")
  return await(Jobs.capture(directory .. "/parent/root")), directory
end

t:test("create uses its captured directory for nested paths and parent inputs", function()
  local captured, directory = fixture()
  local nested = await(Jobs.create(captured.data, captured.resource, "nested/deeper/file.lua", false))
  t.assert_true(nested.success, nested.error)
  t.assert_eq("file", vim.uv.fs_stat(directory .. "/parent/root/nested/deeper/file.lua").type)
  local sibling = await(Jobs.create(captured.data, captured.resource, "../sibling/empty", true))
  t.assert_true(sibling.success, sibling.error)
  t.assert_eq("directory", vim.uv.fs_stat(directory .. "/parent/sibling/empty").type)
  t.assert_false(Jobs.pending())
end)

t:test("parent inputs cannot rebind an ancestor replaced after capture", function()
  local captured, directory = fixture()
  assert(vim.uv.fs_rename(directory .. "/parent", directory .. "/original"))
  vim.fn.mkdir(directory .. "/parent/root", "p")
  local result = await(Jobs.create(captured.data, captured.resource, "../created.txt", false))
  t.assert_false(result.success)
  t.assert_true(result.error ~= nil, "stale ancestor must be reported")
  t.assert_nil(vim.uv.fs_stat(directory .. "/parent/created.txt"))
  t.assert_nil(vim.uv.fs_stat(directory .. "/original/created.txt"))
  t.assert_false(Jobs.pending())
end)

t:test("an explicit target on another volume resolves the new directory", function()
  local destination = newproxy(false)
  local requested, plan
  local data = {
    resolve = function(_, path)
      requested = path
      return Future.resolve(destination)
    end,
  }
  t:patch_table(Jobs, "run", function(_, value)
    plan = value
    return Future.resolve({ success = true })
  end)
  local result = await(Jobs.create(data, {}, "D:/archive/created.txt", false))
  t.assert_true(result.success)
  t.assert_eq("D:/archive", requested)
  t.assert_true(plan.target == destination)
  t.assert_eq("created.txt", plan.path)
  t.assert_false(plan.directory)
end)

t:test("copy to path asks relative to the cwd with a -copy default and confirms overwriting", function()
  local directory = t:tempdir()
  -- The source sits below the cwd, so its default and the answers show which directory they are relative to.
  vim.fn.mkdir(directory .. "/src/folder", "p")
  vim.fn.writefile({ "hello" }, directory .. "/src/alpha.lua")
  vim.fn.writefile({ "other" }, directory .. "/taken.lua")
  t:patch_table(dot.path, "cwd", function()
    return directory
  end)
  t:patch_table(stl.reporter, "info", function() end)
  local prompts, answers = {}, {} ---@type table[], string[]
  t:patch_table(vim.ui, "input", function(options, callback)
    prompts[#prompts + 1] = options
    callback(table.remove(answers, 1))
  end)

  answers = { "nested/deeper/alpha.lua" }
  local copied = await(Jobs.copy_to_path(directory .. "/src/alpha.lua"))
  t.assert_eq("Copy to: ", prompts[1].prompt)
  t.assert_eq("src/alpha-copy.lua", prompts[1].default)
  t.assert_eq(directory .. "/nested/deeper/alpha.lua", copied, "missing directories are created")
  t.assert_same({ "hello" }, vim.fn.readfile(copied))

  answers = {}
  t.assert_nil(await(Jobs.copy_to_path(directory .. "/src/folder")), "an empty answer copies nothing")
  t.assert_eq("src/folder-copy", prompts[#prompts].default)

  answers = { "taken.lua", "no" }
  t.assert_nil(await(Jobs.copy_to_path(directory .. "/src/alpha.lua")), "a declined overwrite copies nothing")
  t.assert_true(prompts[#prompts].prompt:find("Overwrite existing target?", 1, true) ~= nil)
  t.assert_same({ "other" }, vim.fn.readfile(directory .. "/taken.lua"))
  answers = { "taken.lua", "yes" }
  t.assert_eq(directory .. "/taken.lua", await(Jobs.copy_to_path(directory .. "/src/alpha.lua")))
  t.assert_same({ "hello" }, vim.fn.readfile(directory .. "/taken.lua"))
  t.assert_false(Jobs.pending())
end)

t:test("show info opens the Explorer's file info with the details of the resource", function()
  local directory = t:tempdir()
  vim.fn.writefile({ "hello" }, directory .. "/alpha.lua")
  local shown ---@type table|nil
  t:patch_table(require("era.view.fileinfo"), "new", function(props)
    shown = props
    return { open = function() end }
  end)
  await(Jobs.show_info(directory .. "/alpha.lua"))
  local props = assert(shown)
  t.assert_eq(directory .. "/alpha.lua", props.filepath)
  t.assert_eq("file", props.kind)
  t.assert_true(props.details ~= nil, "details")
end)

t:test("show info opens nothing once the window it was asked from has lost the focus", function()
  local directory = t:tempdir()
  vim.fn.writefile({ "hello" }, directory .. "/alpha.lua")
  local opened = false
  t:patch_table(require("era.view.fileinfo"), "new", function()
    opened = true
    return { open = function() end }
  end)
  local shown = Jobs.show_info(directory .. "/alpha.lua")
  t:window(t:buffer(), { relative = "editor", row = 0, col = 0, width = 20, height = 1 }, true)
  await(shown)
  t.assert_false(opened)
end)

t:test("copy to path resolves a terminal . or .. before creating parents, as the Explorer does", function()
  for _, case in ipairs({ { input = "dest/." }, { input = "dest/sub/.." }, { input = "dest/missing/..", fails = true } }) do
    local directory = t:tempdir()
    vim.fn.mkdir(directory .. "/source", "p")
    vim.fn.mkdir(directory .. "/dest/sub", "p")
    vim.fn.writefile({ "a" }, directory .. "/source/a")
    t:patch_table(dot.path, "cwd", function()
      return directory
    end)
    t:patch_table(stl.reporter, "info", function() end)
    t:patch_table(vim.ui, "input", function(options, callback)
      callback(options.inputtype == "confirmation" and "y" or case.input)
    end)
    local ok, copied = t.settle(Jobs.copy_to_path(directory .. "/source"))
    if case.fails then
      t.assert_false(ok, case.input)
      t.assert_true(copied:find("stack traceback", 1, true) == nil, copied)
      t.assert_nil(vim.uv.fs_stat(directory .. "/dest/missing"), "a failed resolution creates no parent")
    else
      t.assert_true(ok, copied)
      t.assert_eq(directory .. "/dest", copied, case.input)
      t.assert_same({ "a" }, vim.fn.readfile(directory .. "/dest/a"), case.input .. " merges into dest")
    end
    t.assert_nil(vim.uv.fs_stat(directory .. "/a"), case.input)
    t.assert_false(Jobs.pending())
  end
end)

t:test("copy to a path under a file reports that its parent is not a directory, as the Explorer does", function()
  local directory = t:tempdir()
  vim.fn.writefile({ "a" }, directory .. "/a.lua")
  vim.fn.writefile({ "b" }, directory .. "/b.lua")
  t:patch_table(dot.path, "cwd", function()
    return directory
  end)
  t:patch_table(vim.ui, "input", function(_, callback)
    callback("a.lua/b.lua")
  end)
  local ok, error = t.settle(Jobs.copy_to_path(directory .. "/b.lua"))
  t.assert_false(ok)
  t.assert_eq("Target parent is not a directory: " .. directory .. "/a.lua", error)
  t.assert_false(Jobs.pending())
end)

t:test("target directory fails with the reason its missing parents could not be created", function()
  if stl.env.IS_WIN or vim.uv.getuid() == 0 then t.skip("chmod cannot deny directory writes to root or on Windows") end
  local directory = t:tempdir()
  vim.fn.mkdir(directory .. "/locked", "p")
  vim.fn.writefile({ "a" }, directory .. "/a.lua")
  local captured = await(Jobs.capture(directory .. "/a.lua"))
  assert(vim.uv.fs_chmod(directory .. "/locked", 365))
  t:defer(function()
    vim.uv.fs_chmod(directory .. "/locked", 493)
  end)
  local future =
    stl.async.run_future(Jobs.target_directory, captured.data, directory .. "/locked/new/deeper", captured.resource)
  local ok, reason = t.settle(future)
  t.assert_false(ok)
  reason = Jobs.message(reason)
  t.assert_true(reason:match("^create entry: Permission denied") ~= nil, reason)
  t.assert_nil(vim.uv.fs_stat(directory .. "/locked/new"))
  t.assert_false(Jobs.pending())
end)

t:test("target directory starts no creation once cancelled after the transfer check", function()
  local directory = t:tempdir()
  vim.fn.writefile({ "a" }, directory .. "/a.lua")
  local captured = await(Jobs.capture(directory .. "/a.lua"))
  local data = captured.data
  local check, checked = data.check_transfer_target, false
  t:patch_table(data, "check_transfer_target", function(self, ...)
    return check(self, ...):map(function(value)
      checked = true
      return value
    end)
  end)
  local starts = 0
  local future = stl.async.run_future(
    Jobs.target_directory,
    data,
    directory .. "/new",
    captured.resource,
    function(plan)
      starts = starts + 1
      return data:start_create(plan)
    end,
    function()
      return checked
    end
  )
  local ok, value = t.settle(future)
  t.assert_true(ok, value)
  t.assert_nil(value)
  t.assert_true(checked, "the transfer check ran")
  t.assert_eq(0, starts)
  t.assert_nil(vim.uv.fs_stat(directory .. "/new"))
  t.assert_false(Jobs.pending())
end)

t:test("target directory resolves nothing, without an error, when the creation of its parents is cancelled", function()
  local directory = t:tempdir()
  vim.fn.writefile({ "a" }, directory .. "/a.lua")
  local captured = await(Jobs.capture(directory .. "/a.lua"))
  -- A real creation can finish before a cancel reaches it, so a Job that ends cancelled stands in for one.
  local job = {
    status = function()
      return { revision = "1", terminal = true, cancelling = false, cancelled = true, results = 0 }
    end,
    results = function()
      return {}
    end,
    confirm = function() end,
    cancel = function() end,
  }
  local future = stl.async.run_future(
    Jobs.target_directory,
    captured.data,
    directory .. "/new",
    captured.resource,
    function()
      return job
    end
  )
  local ok, value = t.settle(future)
  t.assert_true(ok, value)
  t.assert_nil(value)
  t.assert_nil(vim.uv.fs_stat(directory .. "/new"))
  t.assert_false(Jobs.pending())
end)

t:test("name accepts one trimmed name and rejects what is not one", function()
  t.assert_eq("next.lua", Jobs.name("  next.lua "))
  t.assert_eq("a b", Jobs.name("a b"))
  for _, input in ipairs({ "", "  ", ".", ".." }) do
    t.assert_same({ nil, "Invalid name" }, { Jobs.name(input) }, vim.inspect(input))
  end
  for _, input in ipairs({ "sub/x.lua", "dir/", [[a\b.lua]], "a\tb", "a\nb" }) do
    t.assert_same(
      { nil, "Invalid name: path separator or control character is not allowed" },
      { Jobs.name(input) },
      vim.inspect(input)
    )
  end
end)

t:test("message keeps the reason an error gives without its traceback or source position", function()
  t.assert_eq("boom", Jobs.message("/home/me/nvim/lua/era/m/x.lua:12: boom\nstack traceback:\n\t[C]: in ?"))
  t.assert_eq(
    "InvalidUpdate: bad\nsecond line",
    Jobs.message("InvalidUpdate: bad\nsecond line\nstack traceback:\n\t...")
  )
  t.assert_eq("source disappeared", Jobs.message({ code = "MissingNode", message = "source disappeared" }))
  t.assert_eq("plain", Jobs.message("plain"))
end)

t:test("run fails its Future with the reason alone when the Job cannot start", function()
  local ok, reason = t.settle(Jobs.run({
    start_operation = function()
      error("boom")
    end,
  }, { kind = "delete" }))
  t.assert_false(ok)
  t.assert_eq("boom", reason)
  t.assert_false(Jobs.pending())
end)

---Holds the details every Filetree data reads until the case resolves them.
---@return {path: string, resolve: fun(): nil}[]
local function hold_details()
  local held = {}
  local Data = require("ux.filetree.data")
  local details = Data.details
  t:patch_table(Data, "details", function(self, resource)
    local future, resolve = Future.new_with_resolver()
    local read = details(self, resource)
    held[#held + 1] = {
      path = resource:path(),
      resolve = function()
        read:finally(function(_, value)
          resolve(value)
        end)
      end,
    }
    return future
  end)
  return held
end

---@return string[]
local function capture_panels()
  local opened = {} ---@type string[]
  t:patch_table(require("era.view.fileinfo"), "new", function(props)
    opened[#opened + 1] = props.filepath
    return { open = function() end }
  end)
  return opened
end

t:test("show info shows nothing once its window was left, even after the focus comes back", function()
  local directory = t:tempdir()
  vim.fn.writefile({ "hello" }, directory .. "/alpha.lua")
  local held, opened = hold_details(), capture_panels()
  local origin = vim.api.nvim_get_current_win()
  local other = t:window(t:buffer(), { relative = "editor", row = 0, col = 0, width = 20, height = 1 }, false)
  local shown = Jobs.show_info(directory .. "/alpha.lua")
  t.wait_until(function()
    return #held == 1
  end, 5000)
  vim.api.nvim_set_current_win(other)
  vim.api.nvim_set_current_win(origin)
  held[1].resolve()
  await(shown)
  t.assert_same({}, opened)
end)

t:test("show info shows nothing once its buffer was left in the same window", function()
  local directory = t:tempdir()
  vim.fn.writefile({ "hello" }, directory .. "/alpha.lua")
  local held, opened = hold_details(), capture_panels()
  local origin = vim.api.nvim_get_current_win()
  local shown = Jobs.show_info(directory .. "/alpha.lua")
  t.wait_until(function()
    return #held == 1
  end, 5000)
  t:buffer(nil, { current = true })
  t.assert_eq(origin, vim.api.nvim_get_current_win(), "the buffer changes, not the window")
  held[1].resolve()
  -- The request settles only once it has decided against the panel.
  await(shown)
  t.assert_same({}, opened)
end)

t:test("only the latest show info request shows, whichever details arrive first", function()
  local directory = t:tempdir()
  vim.fn.writefile({ "a" }, directory .. "/a.lua")
  vim.fn.writefile({ "b" }, directory .. "/b.lua")
  local held, opened = hold_details(), capture_panels()
  local first = Jobs.show_info(directory .. "/a.lua")
  local second = Jobs.show_info(directory .. "/b.lua")
  t.wait_until(function()
    return #held == 2
  end, 5000)
  for _, name in ipairs({ "a.lua", "b.lua" }) do
    for _, item in ipairs(held) do
      if vim.endswith(item.path, "/" .. name) then item.resolve() end
    end
    await(name == "a.lua" and first or second)
  end
  t.assert_same({ directory .. "/b.lua" }, opened)
end)

t:test("show info reads a Resource with its data and fails with the reason alone", function()
  local directory = t:tempdir()
  vim.fn.writefile({ "hello" }, directory .. "/alpha.lua")
  local captured = await(Jobs.capture(directory .. "/alpha.lua"))
  local opened = capture_panels()
  local Filetree = require("ux.filetree")
  local open = Filetree.open
  local opens = 0
  t:patch_table(Filetree, "open", function(...)
    opens = opens + 1
    return open(...)
  end)
  await(Jobs.show_info(captured.resource, captured.data))
  t.assert_same({ directory .. "/alpha.lua" }, opened)
  t.assert_eq(0, opens, "a Resource needs no Filetree of its own")
  local ok, error = t.settle(Jobs.show_info(directory .. "/missing.lua"))
  t.assert_false(ok)
  t.assert_true(error:find("stack traceback", 1, true) == nil, error)
  t.assert_same({ directory .. "/alpha.lua" }, opened)
end)

t:test("show info leaves Insert mode first, so the view takes its keys", function()
  local directory = t:tempdir()
  vim.fn.writefile({ "hello" }, directory .. "/alpha.lua")
  local ui = require("__test__.support.ui").open(t, { width = 120, height = 40, runtime = "ark" })
  ui:rpc("nvim_input", "i")
  ui:wait_lua([[return vim.api.nvim_get_mode().mode == "i"]], 5000, "Insert mode")
  ui:lua([[require("era.m.filetree.jobs").show_info(...)]], directory .. "/alpha.lua")
  ui:wait_lua(
    [[return vim.api.nvim_win_get_config(0).relative ~= "" and vim.api.nvim_get_mode().mode == "n"]],
    8000,
    "file info focused in Normal mode"
  )
  ui:rpc("nvim_input", "q")
  ui:wait_lua([[return vim.api.nvim_win_get_config(0).relative == ""]], 5000, "q closes the file info")
end)

t:run()

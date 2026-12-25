local harness = require("__test__.support.harness")
require("ark.bootstrap").setup()

local t = harness.new()
local bootstrap = require("__test__.support.bootstrap")
local picker = require("__test__.specs.era._support.picker")
local treeview = require("__test__.specs.ux.treeview._support.treeview")
local Paths = require("era.view.result_paths")
local Jobs = require("era.m.filetree.jobs")
local Future = require("stl.c.future")

---Writes `names` under a new root, each file holding its own name and a name ending in "/" making a directory, and
---shows a picker over the files there. The root is the startup cwd that path inputs resolve against, while the process
---works in another new directory, so a path resolved against the wrong one cannot land in the checkout.
---@param names                         string[]
---@return era.m.picker.FiletreeComposer composer
---@return string root
local function open(names)
  local root, elsewhere = t:tempdir(), t:tempdir()
  local files = {} ---@type string[]
  for _, name in ipairs(names) do
    vim.fn.mkdir(vim.fs.dirname(root .. "/" .. name), "p")
    if name:sub(-1) ~= "/" then
      vim.fn.writefile({ name }, root .. "/" .. name)
      files[#files + 1] = root .. "/" .. name
    end
  end
  t:patch_table(dot.path, "cwd", function()
    return root
  end)
  local cwd = assert(vim.uv.cwd())
  vim.api.nvim_set_current_dir(elsewhere)
  t:defer(function()
    vim.api.nvim_set_current_dir(cwd)
  end)
  local composer = picker.filetree_composer(t, "operations-" .. vim.uv.hrtime())
  composer:reset_filepaths(root, files, false)
  picker.show_result(composer, 80, 14)
  treeview.await(composer._treeview:ready())
  return composer, root
end

---@param composer                      era.m.picker.FiletreeComposer
---@param path                          string
---@return nil
local function cursor(composer, path)
  local tree = composer._treeview
  treeview.await(tree:ready())
  composer.result:set_lnum_current(assert(tree:retrieve_lnum(Paths.key(path)), "no row for " .. path))
  treeview.await(tree:ready())
end

---Runs the file operation `kind` on the cursor item of `composer` until it settles, answering its prompts with
---`answers` in turn, and returns the prompts it opened. A confirmation that opens a picker fails.
---@param composer                      era.m.picker.FiletreeComposer
---@param kind                          "create"|"delete"|"rename"|"move"
---@param answers                       (string|nil)[]
---@return table[]
local function operate(composer, kind, answers)
  local prompts = {} ---@type table[]
  local restore_input = t:patch_table(vim.ui, "input", function(options, callback)
    prompts[#prompts + 1] = options
    callback(table.remove(answers, 1))
  end)
  local restore_select = t:patch_table(vim.ui, "select", function()
    error("a confirmation must not open a picker", 0)
  end)
  composer:__file_operation__(kind)
  t.wait_until(function()
    return not composer._file_operation_busy and not Jobs.pending()
  end, 10000)
  restore_select()
  restore_input()
  return prompts
end

---@param root                          string
---@return string[]
local function listing(root)
  local names = {} ---@type string[]
  for name, kind in vim.fs.dir(root, { depth = 4 }) do
    names[#names + 1] = name .. (kind == "directory" and "/" or "")
  end
  table.sort(names)
  return names
end

t:test("rename takes one name and keeps the entry in its directory, refusing a path with the shared message", function()
  local composer, root = open({ "a.lua", "dir/inner.lua" })
  local reports = bootstrap.with_reporter(t)
  cursor(composer, root .. "/dir/inner.lua")
  local prompts = operate(composer, "rename", { "sub/x.lua" })
  t.assert_eq("inner.lua", prompts[1].default)
  t.assert_same(
    { "Invalid name: path separator or control character is not allowed" },
    bootstrap.messages(reports.error),
    "the name is refused before any Job"
  )
  t.assert_same({ "a.lua", "dir/", "dir/inner.lua" }, listing(root))
  operate(composer, "rename", { "renamed.lua" })
  t.assert_same({ "a.lua", "dir/", "dir/renamed.lua" }, listing(root))
  t.assert_eq(1, #reports.error)
end)

t:test("a directory renames by its plain name, which the prompt offers, and refuses a trailing slash", function()
  local composer, root = open({ "a.lua", "dir/inner.lua" })
  local reports = bootstrap.with_reporter(t)
  cursor(composer, root .. "/dir")
  local prompts = operate(composer, "rename", { "dir2/" })
  t.assert_eq("dir", prompts[1].default)
  t.assert_same(
    { "Invalid name: path separator or control character is not allowed" },
    bootstrap.messages(reports.error)
  )
  operate(composer, "rename", { "dir2" })
  t.assert_same({ "a.lua", "dir2/", "dir2/inner.lua" }, listing(root))
  t.assert_eq(1, #reports.error)
end)

t:test("rename takes the name without the blanks around it", function()
  local composer, root = open({ "a.lua" })
  local reports = bootstrap.with_reporter(t)
  cursor(composer, root .. "/a.lua")
  operate(composer, "rename", { "  spaced.lua " })
  t.assert_same({ "spaced.lua" }, listing(root))
  t.assert_same({}, bootstrap.messages(reports.error))
  t.assert_same({ "move: spaced.lua" }, bootstrap.messages(reports.info))
end)

for _, case in ipairs({
  { name = " lead.lua" },
  { name = "a\tb.lua", unix = "Windows refuses a control character in a filename" },
  { name = "notes ", unix = "Windows drops a trailing space from a filename" },
}) do
  t:test("accepting the offered name " .. vim.inspect(case.name) .. " renames nothing", function()
    if case.unix and stl.env.IS_WIN then t.skip(case.unix) end
    local composer, root = open({ case.name })
    local reports = bootstrap.with_reporter(t)
    cursor(composer, root .. "/" .. case.name)
    local prompts = operate(composer, "rename", { case.name })
    t.assert_eq(case.name, prompts[1].default)
    t.assert_same({ case.name }, listing(root))
    t.assert_same({}, bootstrap.messages(reports.error))
    t.assert_same({}, bootstrap.messages(reports.info))
  end)
end

t:test("rename and move ask before overwriting through the confirmation input that shows both paths", function()
  local composer, root = open({ "a.lua", "b.lua", "c.lua" })
  local reports = bootstrap.with_reporter(t)
  cursor(composer, root .. "/a.lua")
  local prompts = operate(composer, "rename", { "b.lua", "n" })
  t.assert_eq(2, #prompts)
  t.assert_eq("confirmation", prompts[2].inputtype)
  local overwrite = prompts[2].prompt ---@type string
  t.assert_true(
    overwrite:match('^Overwrite existing target%?\nTarget: ".-/b%.lua"\nSource: ".-/a%.lua"$') ~= nil,
    overwrite
  )
  t.assert_same({ "b.lua" }, vim.fn.readfile(root .. "/b.lua"), "a declined overwrite keeps the target")
  prompts = operate(composer, "move", { "c.lua", "y" })
  t.assert_eq("confirmation", prompts[2].inputtype)
  t.assert_same({ "b.lua", "c.lua" }, listing(root))
  t.assert_same({ "a.lua" }, vim.fn.readfile(root .. "/c.lua"), "a confirmed overwrite replaces the target")
  t.assert_same({}, bootstrap.messages(reports.error))
end)

t:test("move resolves a relative path against the startup cwd, not the cwd a :cd set", function()
  local composer, root = open({ "a.lua", "dir/inner.lua" })
  bootstrap.with_reporter(t)
  local cwd = assert(vim.uv.cwd())
  vim.api.nvim_set_current_dir(root .. "/dir")
  t:defer(function()
    vim.api.nvim_set_current_dir(cwd)
  end)
  cursor(composer, root .. "/a.lua")
  operate(composer, "move", { "probe/moved.lua" })
  t.assert_same({ "dir/", "dir/inner.lua", "probe/", "probe/moved.lua" }, listing(root))
end)

t:test("om offers the path of a directory without a trailing slash", function()
  local composer, root = open({ "dir/inner.lua" })
  local reports = bootstrap.with_reporter(t)
  cursor(composer, root .. "/dir")
  local prompts = operate(composer, "move", {})
  t.assert_eq(root .. "/dir", prompts[1].default)
  t.assert_same({ "dir/", "dir/inner.lua" }, listing(root))
  t.assert_same({}, bootstrap.messages(reports.error))
end)

t:test("delete says that it deletes permanently, and does so with explorer.trash on", function()
  local composer, root = open({ "a.lua", "dir/inner.lua" })
  local reports = bootstrap.with_reporter(t)
  t:patch_table(dot.context.explorer.trash, "snapshot", function()
    return true
  end)
  local kinds = {} ---@type string[]
  local run = Jobs.run
  -- Only a deletion reaches the real Job, so a regression to trash cannot move the directory into the recycle bin.
  t:patch_table(Jobs, "run", function(data, plan, overwrite)
    kinds[#kinds + 1] = plan.kind
    if plan.kind ~= "delete" then return Future.reject("unexpected " .. tostring(plan.kind)) end
    return run(data, plan, overwrite)
  end)
  cursor(composer, root .. "/dir")
  local prompts = operate(composer, "delete", { "y" })
  t.assert_eq("confirmation", prompts[1].inputtype)
  t.assert_eq('Permanently delete "dir/"?', prompts[1].prompt)
  t.assert_same({ "delete" }, kinds)
  t.assert_same({ "a.lua" }, listing(root))
  t.assert_same({}, bootstrap.messages(reports.error))
end)

t:test("a offers the directory of the cursor item, whose prefix alone creates nothing", function()
  local composer, root = open({ "a.lua", "dir/inner.lua" })
  local reports = bootstrap.with_reporter(t)
  for _, case in ipairs({ { "a.lua", "" }, { "dir", "dir/" }, { "dir/inner.lua", "dir/" } }) do
    cursor(composer, root .. "/" .. case[1])
    t.assert_eq(case[2], operate(composer, "create", {})[1].default, case[1])
  end
  operate(composer, "create", { "dir/" })
  t.assert_same({}, bootstrap.messages(reports.error), "an unchanged prefix is not a path to create")
  operate(composer, "create", { "dir/new.lua" })
  t.assert_same({ "a.lua", "dir/", "dir/inner.lua", "dir/new.lua" }, listing(root))
end)

t:test("a completed operation reports what it made, and a failure reports its reason alone", function()
  local composer, root = open({ "a.lua", "b.lua" })
  local reports = bootstrap.with_reporter(t)
  cursor(composer, root .. "/a.lua")
  operate(composer, "create", { "b.lua" })
  t.assert_same({ "new path already exists" }, bootstrap.messages(reports.error))
  operate(composer, "create", { "c.lua" })
  operate(composer, "rename", { "d.lua" })
  cursor(composer, root .. "/b.lua")
  operate(composer, "move", { "e.lua" })
  cursor(composer, root .. "/e.lua")
  operate(composer, "delete", { "yes" })
  t.assert_same({ "create: c.lua", "move: d.lua", "move: e.lua", "delete: e.lua" }, bootstrap.messages(reports.info))
  t.assert_same({ "c.lua", "d.lua" }, listing(root))
end)

t:test("c reports a failed copy by its reason alone", function()
  local composer, root = open({ "a.lua", "b.lua" })
  local reports = bootstrap.with_reporter(t)
  cursor(composer, root .. "/b.lua")
  t:patch_table(vim.ui, "input", function(_, callback)
    callback("a.lua/b.lua")
  end)
  composer:__copy_node__()
  t.wait_until(function()
    return not composer._file_operation_busy and not Jobs.pending()
  end, 10000)
  t.assert_same({ "Target parent is not a directory: " .. root .. "/a.lua" }, bootstrap.messages(reports.error))
  t.assert_same({ "a.lua", "b.lua" }, listing(root))
end)

t:run()

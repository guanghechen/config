local t = require("__test__.support.harness").new()
local fixture = require("__test__.specs.era.m.explorer._support.explorer").new(t)
local Session = require("era.m.explorer.session")
local await, root_is, write = fixture.await, fixture.root_is, fixture.write

---Makes the first later `Session.open` return `pending` instead of opening.
---@param pending                       stl.c.Future
---@return fun() restore
local function hold_open(pending)
  local open, first = Session.open, true
  return t:patch_table(Session, "open", function(...)
    if first then
      first = false
      return pending
    end
    return open(...)
  end)
end

t:test("a missing constructor workspace does not block another root and can be recreated", function()
  local path = t:tempdir()
  local workspace, target = path .. "/missing", path .. "/target"
  assert(vim.uv.fs_mkdir(target, 448))
  fixture.write(target .. "/file")
  local widget = fixture.create({ name = "missing-workspace", root = workspace })
  fixture.await(widget:set_root(target))
  root_is(widget, target)
  t.assert_eq(workspace, widget:context().native:workspace_path())
  t.assert_nil(widget:context().native:workspace())
  t.assert_eq(nil, widget._open_error)
  assert(vim.uv.fs_mkdir(workspace, 448))
  fixture.write(workspace .. "/restored")
  fixture.await(widget:action():root("workspace"))
  root_is(widget, workspace)
end)

t:test("an observed workspace keeps its resolved path after obsolete parent components disappear", function()
  for _, replace in ipairs({ false, true }) do
    local path = t:tempdir()
    for _, name in ipairs({ "unused", "workspace", "other" }) do
      assert(vim.uv.fs_mkdir(path .. "/" .. name, 448))
    end
    fixture.write(path .. "/workspace/file")
    fixture.write(path .. "/other/file")
    local input = path .. "/unused/../workspace"
    local widget = fixture.create({ name = "resolved-workspace-" .. tostring(replace), root = input })
    if replace then
      fixture.await(widget:set_root(input .. "/"))
    else
      widget:focus()
      fixture.await(widget._ready)
    end
    local workspace = widget:context():root():path()
    root_is(widget, workspace)
    t.assert_true(widget:context().native:workspace() ~= nil)
    t.assert_eq(workspace, widget:context().native:workspace_path())
    fixture.await(widget:set_root(path .. "/other"))
    root_is(widget, path .. "/other")
    assert(vim.uv.fs_rmdir(path .. "/unused"))
    fixture.await(widget:action():root("workspace"))
    root_is(widget, workspace)
  end
end)

t:test("cold child replacement retains a workspace observed through filesystem parent resolution", function()
  for _, linked in ipairs({ false, true }) do
    if linked and stl.env.IS_WIN then
      break
    end
    local path = t:tempdir()
    local prefix = path
    if linked then
      assert(vim.uv.fs_mkdir(path .. "/outside", 448))
      assert(vim.uv.fs_mkdir(path .. "/outside/leaf", 448))
      assert(vim.uv.fs_symlink("outside/leaf", path .. "/unused"))
      prefix = path .. "/outside"
    else
      assert(vim.uv.fs_mkdir(path .. "/unused", 448))
    end
    assert(vim.uv.fs_mkdir(prefix .. "/workspace", 448))
    assert(vim.uv.fs_mkdir(prefix .. "/workspace/sub", 448))
    fixture.write(prefix .. "/workspace/sub/file")
    local input = path .. "/unused/../workspace"
    local widget = fixture.create({ name = "child-workspace-" .. tostring(linked), root = input })
    fixture.await(widget:set_root(input .. "/sub"))
    root_is(widget, prefix .. "/workspace/sub")
    t.assert_true(widget:context().native:workspace() ~= nil)
    t.assert_eq(prefix .. "/workspace", widget:context().native:workspace_path())
    if linked then
      assert(vim.uv.fs_unlink(path .. "/unused"))
    else
      assert(vim.uv.fs_rmdir(path .. "/unused"))
    end
    fixture.await(widget:action():root("workspace"))
    root_is(widget, prefix .. "/workspace")
  end
end)

t:test("parent traversal after a child symlink cannot rebind workspace to an external ancestor", function()
  if stl.env.IS_WIN then
    t.skip("needs Unix symbolic links and aliases")
  end
  local path = t:tempdir()
  for _, name in ipairs({ "workspace", "outside", "outside/leaf", "outside/other" }) do
    assert(vim.uv.fs_mkdir(path .. "/" .. name, 448))
  end
  fixture.write(path .. "/workspace/file")
  fixture.write(path .. "/outside/other/file")
  assert(vim.uv.fs_symlink("../outside/leaf", path .. "/workspace/link"))
  local widget = fixture.create({ name = "external-parent-workspace", root = path .. "/workspace" })
  fixture.await(widget:set_root(path .. "/workspace/link/../other"))
  root_is(widget, path .. "/outside/other")
  t.assert_eq(path .. "/workspace", widget:context().native:workspace_path())
  fixture.await(widget:action():root("workspace"))
  root_is(widget, path .. "/workspace")
end)

t:test("replacement roots discard queued navigation and late opening completion", function()
  for _, success in ipairs({ false, true }) do
    local path = t:tempdir()
    for _, name in ipairs({ "one", "two" }) do
      assert(vim.uv.fs_mkdir(path .. "/" .. name, 448))
      fixture.write(path .. "/" .. name .. "/file")
    end
    local resolve, reject
    local pending = stl.c.Future.new(function(done, fail)
      resolve, reject = done, fail
    end)
    local open = Session.open
    local restore = hold_open(pending)
    local widget = fixture.create({ name = "replaced-opening-" .. tostring(success), root = path })
    local reveal = widget:reveal(path .. "/one/file")
    widget:set_root(path .. "/one")
    fixture.await(widget:set_root(path .. "/two"))
    root_is(widget, path .. "/two")
    local session = widget:context()
    local navigation_calls = 0
    if success then
      local obsolete = fixture.await(open(path, widget:get_display(), nil, path))
      t:patch_table(obsolete, "navigate_path", function()
        navigation_calls = navigation_calls + 1
        return stl.c.Future.resolve({ kind = "NoChange" })
      end)
      resolve(obsolete)
      t.wait_until(function()
        return obsolete._disposed
      end, 10000)
    else
      reject("ProviderError: obsolete opening")
    end
    fixture.await(reveal)
    t.assert_eq(0, navigation_calls, "obsolete opening must not receive queued navigation")
    t.assert_eq(session, (widget:context()))
    t.assert_eq(path, session.native:workspace_path())
    t.assert_eq(nil, widget._open_error)
    root_is(widget, path .. "/two")
    restore()
  end
end)

t:test("a shared-data workspace renamed after resolution retains its observed occurrence", function()
  local path = t:tempdir()
  assert(vim.uv.fs_mkdir(path .. "/child", 448))
  fixture.write(path .. "/child/file")
  local owner = fixture.widget(path)
  fixture.cursor(owner, path .. "/child")
  local data = owner:context().data
  local create_state, moved = data.create_state, false
  t:patch_table(data, "create_state", function(self, root, display)
    if not moved then
      moved = true
      fixture.await(owner:action():operate({ kind = "rename", name = "renamed" }))
      fixture.idle(owner)
      t.assert_true(vim.uv.fs_stat(path .. "/renamed") ~= nil)
    end
    return create_state(self, root, display)
  end)
  local widget = fixture.create({ name = "concurrent-workspace", root = path .. "/child", data = data })
  widget:focus()
  fixture.await(widget._ready)
  root_is(widget, path .. "/renamed")
  t.assert_true(widget:context().native:workspace() ~= nil)
  t.assert_eq(path .. "/renamed", widget:context().native:workspace_path())
  fixture.await(widget:set_root(path))
  root_is(widget, path)
  fixture.await(widget:action():root("workspace"))
  root_is(widget, path .. "/renamed")
end)

t:test("custom roots and shared data fix their own workspace while a shared session retains its owner", function()
  local path = t:tempdir()
  for _, name in ipairs({ "custom", "independent", "destination" }) do
    assert(vim.uv.fs_mkdir(path .. "/" .. name, 448))
    fixture.write(path .. "/" .. name .. "/file")
  end
  local owner = fixture.widget(path .. "/custom")
  local shared = fixture.create({ name = "shared-workspace", root = path, session = (owner:context()) })
  fixture.await(shared:set_root(path .. "/destination"))
  root_is(shared, path .. "/destination")
  t.assert_eq((owner:context()), (shared:context()))
  t.assert_eq(path .. "/custom", shared:context().native:workspace_path())

  local independent = fixture.create({
    name = "independent-workspace",
    root = path .. "/independent",
    data = owner:context().data,
  })
  fixture.await(independent:set_root(path .. "/destination"))
  root_is(independent, path .. "/destination")
  t.assert_eq(path .. "/independent", independent:context().native:workspace_path())
  t.assert_eq(path .. "/custom", owner:context().native:workspace_path())
  fixture.await(independent:action():root("workspace"))
  root_is(independent, path .. "/independent")
end)

t:test("one failed opening reports once across views, display changes and reveal; each retry reports once", function()
  local reported = #fixture.messages
  local path = t:tempdir() .. "/missing"
  local widget = fixture.create({ name = "opening-reports", root = path })
  widget:focus()
  widget:toggle_flag(4)
  widget:reveal(path .. "/file")
  vim.cmd.tabnew()
  local tabnr = vim.api.nvim_get_current_tabpage()
  t:defer(function()
    if vim.api.nvim_tabpage_is_valid(tabnr) then
      vim.api.nvim_set_current_tabpage(tabnr)
      vim.cmd("tabclose!")
    end
  end)
  widget:focus()
  t.wait_until(function()
    return widget._ready:is_failed() and not widget._display_scheduled
  end, 10000)
  t.assert_eq(reported + 1, #fixture.messages)
  local report = fixture.messages[reported + 1]
  t.assert_true(report:find("NotFound", 1, true) ~= nil)
  t.assert_true(report:find("R in Explorer", 1, true) ~= nil)
  t.assert_true(report:find("stack traceback", 1, true) == nil)
  t.assert_true(
    widget._ready:get_error():find("stack traceback", 1, true) ~= nil,
    "the Future retains diagnostic detail"
  )

  local previous = widget._ready
  vim.api.nvim_feedkeys("R", "xt", false)
  t.wait_until(function()
    return widget._ready ~= previous and widget._ready:is_failed()
  end, 10000)
  t.assert_eq(reported + 2, #fixture.messages)
  assert(vim.uv.fs_mkdir(path, 448))
  fixture.write(path .. "/file")
  fixture.await(widget:refresh())
  fixture.shown(widget, 1)
  t.assert_eq(reported + 2, #fixture.messages)
  t.assert_eq(nil, widget._open_error)
end)

t:test("late opening failures cannot report or reclaim a newer opening or disposed widget", function()
  for _, dispose in ipairs({ false, true }) do
    local reported = #fixture.messages
    local reject
    local pending = stl.c.Future.new(function(_, fail)
      reject = fail
    end)
    local restore = hold_open(pending)
    local path = t:tempdir()
    fixture.write(path .. "/file")
    local widget = fixture.create({ name = "obsolete-opening-" .. tostring(dispose), root = path })
    widget:focus()
    if dispose then
      widget:dispose()
    else
      fixture.await(widget:set_root(path))
      fixture.shown(widget)
    end
    reject("ProviderError: obsolete opening")
    t.assert_eq(reported, #fixture.messages)
    t.assert_eq(nil, widget._open_error)
    if not dispose then
      t.assert_true(widget:context() ~= nil)
    end
    restore()
  end
end)

t:test("a view attachment failure after a successful opening still reports", function()
  local reported = #fixture.messages
  local path = t:tempdir()
  fixture.write(path .. "/file")
  local widget = fixture.create({ name = "attachment-error", root = path })
  fixture.await(widget._ready)
  t:patch_table(require("ux.filetree"), "attach", function()
    error("attachment failed", 0)
  end)
  widget:focus()
  t.assert_eq(reported + 1, #fixture.messages)
  t.assert_true(fixture.messages[reported + 1]:find("attachment failed", 1, true) ~= nil)
  t.assert_eq(nil, widget._open_error)
end)

t:test("failed initial open remains closable and refresh retries after the directory appears", function()
  local root = t:tempdir()
  local path = root .. "/missing"
  local widget = fixture.create({ name = "failed-open", root = path })
  widget:focus()
  t.wait_until(function()
    return widget._ready:is_failed()
  end, 10000)
  t.assert_true(widget:status_text():find("open failed", 1, true) ~= nil)
  local keys = {}
  for _, value in ipairs(vim.api.nvim_buf_get_keymap(widget:get_bufnr(), "n")) do
    keys[value.lhs] = true
  end
  t.assert_true(keys.q and keys.R)
  assert(vim.uv.fs_mkdir(path, 448))
  write(path .. "/file")
  await(widget:refresh())
  fixture.shown(widget, 1)
  t.assert_true(widget._open_error == nil)
end)

t:test("a replaced loading placeholder cannot be claimed by a late attach", function()
  local Session = require("era.m.explorer.session")
  local open = Session.open
  local pending, resolve = stl.c.Future.new_with_resolver()
  local opening, session
  t:defer(function()
    if session then
      session:dispose()
    end
  end)
  t:patch_table(Session, "open", function(...)
    opening = open(...)
    return pending
  end)
  local path = t:tempdir()
  write(path .. "/a")
  local widget = fixture.create({ name = "pending-owner", root = path })
  local winnr = widget:focus()
  local bufnr = t:buffer(nil, { listed = true })
  t:defer(function()
    if vim.api.nvim_win_is_valid(winnr) then
      vim.api.nvim_win_close(winnr, true)
    end
  end)
  session = await(opening)
  vim.api.nvim_win_call(winnr, function()
    vim.cmd.buffer({ args = { tostring(bufnr) }, bang = true })
  end)
  vim.api.nvim_set_option_value("winbar", "loading replacement", { win = winnr })
  widget:render_winbar()
  t.assert_false(widget:isvisible())
  widget:hide()
  t.assert_true(vim.api.nvim_win_is_valid(winnr))
  local reopened = widget:focus()
  resolve(session)
  fixture.shown(widget)
  t.assert_eq(bufnr, vim.api.nvim_win_get_buf(winnr))
  t.assert_eq("loading replacement", vim.api.nvim_get_option_value("winbar", { win = winnr }))
  vim.api.nvim_win_close(winnr, true)
  t.assert_eq(reopened, widget:get_winnr())
  t.assert_eq(session, widget:context())
end)

t:run()

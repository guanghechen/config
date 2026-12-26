local t = require("__test__.support.harness").new()
local fixture = require("__test__.specs.era.m.explorer._support.explorer").new(t)
local await = fixture.await
local Task = require("ux.treeview.task")
local treeview = require("__test__.specs.ux.treeview._support.treeview")
local jobs = require("era.m.explorer.jobs")
local Session = require("era.m.explorer.session")

---@return table
local function selected_directory()
  local path = t:tempdir()
  assert(vim.uv.fs_mkdir(path .. "/dir", 448))
  for _, name in ipairs({ "a", "b", "c" }) do
    fixture.write(path .. "/dir/" .. name)
  end
  t:patch_table(dot.path, "workspace", function()
    return path
  end)
  local data = await(fixture.filetree.open(path))
  local dir = await(data:resolve(path .. "/dir"))
  local a = await(data:resolve(path .. "/dir/a"))
  await(data:resolve(path .. "/dir/b"))
  local session = await(require("era.m.explorer.session").open(path, { mode = "tree" }, data))
  t:defer(function()
    session:dispose()
  end)
  -- No attached view: the remaining directory page must be requested by the action itself.
  local view = {
    winnr = vim.api.nvim_get_current_win(),
    frame = function()
      return session.state:snapshot()
    end,
    _visual_mode = function()
      return nil
    end,
  }
  local action = require("era.m.explorer.action").new({
    context = function()
      return session, view
    end,
  })
  local frame = session.state:snapshot()
  local row = assert(frame:position(dir:node()))
  await(require("ux.treeview.async").run(session.native:mark(frame, row, row, "copy", false)))
  return { path = path, session = session, view = view, action = action, directory = dir:node(), excluded = a:node() }
end

---@param selected                      table
---@return nil
local function make_pending(selected)
  await(selected.session.state:deselect_node({ selected.excluded }, true))
  local inspected = await(selected.session.state:inspect_selection())
  t.assert_true(inspected.summary.pending)
  t.assert_eq(1, inspected.subtree_roots:len())
end

t:test("copying paths offers the choices one row below and four columns right of the cursor", function()
  local selected = selected_directory()
  local parent = vim.api.nvim_get_current_win() ---@type integer
  -- A float opened with the intended offset from the same cursor gives the expected placement.
  local reference = t:window(t:buffer(), {
    relative = "cursor",
    row = 1,
    col = 4,
    width = 1,
    height = 1,
  })
  local expected = vim.api.nvim_win_get_config(reference)
  vim.api.nvim_win_close(reference, true)

  await(selected.action:auxiliary("copy_path"))
  local popup = vim.api.nvim_get_current_win() ---@type integer
  t:defer(function()
    if vim.api.nvim_win_is_valid(popup) then vim.api.nvim_win_close(popup, true) end
  end)

  t.assert_eq(stl.e.WinTypeEnum.SELECT, vim.w[popup].wintype, "the copy choices")
  local config = vim.api.nvim_win_get_config(popup)
  t.assert_eq(expected.relative, config.relative, "relative to the cursor")
  t.assert_eq(parent, config.win, "anchored to the Explorer window")
  t.assert_eq(expected.row, config.row, "one row below the cursor")
  t.assert_eq(expected.col, config.col, "four columns right of the cursor")
end)

t:test("read-only selection loads missing children without scanning a fully selected directory", function()
  local selected = selected_directory()
  local copied = fixture.record_copy()
  await(selected.action:auxiliary("copy_path"))
  t.assert_same({ selected.path .. "/dir" }, copied.filepaths)
  make_pending(selected)
  copied.filepaths = nil
  await(selected.action:auxiliary("copy_path"))
  t.assert_same({ selected.path .. "/dir/b", selected.path .. "/dir/c" }, copied.filepaths)
  t.assert_false(await(selected.session.state:inspect_selection()).summary.pending)
  t.assert_false(selected.session:busy())
  t.assert_eq(2, await(selected.session.state:inspect_selection()).subtree_roots:len())
  t.assert_eq("copy", selected.session:mode())
end)

t:test("a paged directory exports every selected file once after excluding one child", function()
  local selected = selected_directory()
  for index = 4, 3000 do
    fixture.write(string.format("%s/dir/file-%04d", selected.path, index))
  end
  make_pending(selected)
  local copied = fixture.record_copy()
  await(selected.action:auxiliary("copy_path"))
  t.assert_eq(2999, #copied.filepaths)
  local seen = {}
  for _, path in ipairs(copied.filepaths) do
    t.assert_false(seen[path] == true, "duplicate source: " .. path)
    t.assert_false(path == selected.path .. "/dir/a")
    seen[path] = true
  end
  t.assert_true(seen[selected.path .. "/dir/c"] and seen[selected.path .. "/dir/file-3000"])
  t.assert_eq("copy", selected.session:mode())
  t.assert_false(selected.session:busy())
end)

t:test("cancelling source loading discards late results and preserves the selection for retry", function()
  local selected = selected_directory()
  make_pending(selected)
  local pending, resolve = stl.c.Future.new_with_resolver()
  local waiting = false
  local restore = t:patch_table(Task, "prepare_sources", function()
    waiting = true
    return pending
  end)
  local copied = fixture.record_copy()
  local future = selected.action:auxiliary("copy_path")
  t.wait_until(function()
    return waiting
  end, 10000)
  t.assert_true(selected.session:busy() and jobs.pending())
  t.assert_eq("loading selection · <Space> cancel", selected.session:status_text())
  local ok = t.settle(selected.action:auxiliary("copy_path"))
  t.assert_false(ok)
  t:patch_table(vim.ui, "select", function(items, _, done)
    t.assert_true(vim.tbl_contains(items, "Cancel operation"))
    done("Cancel operation")
  end)
  selected.action:menu()
  resolve({ kind = "Ready" })
  await(future)
  t.assert_nil(copied.filepaths)
  t.assert_false(selected.session:busy() or jobs.pending())
  t.assert_eq("copy", selected.session:mode())
  restore()
  t.wait_until(function()
    return not selected.session.data:native():is_busy()
  end, 10000)
  await(selected.action:auxiliary("copy_path"))
  t.assert_eq(2, #copied.filepaths)
end)

t:test("a preparation rejection releases its lock without consuming the selection", function()
  local selected = selected_directory()
  make_pending(selected)
  t:patch_table(Task, "prepare_sources", function()
    return stl.c.Future.resolve({ kind = "Rejected", error = { code = "Io", message = "directory is unavailable" } })
  end)
  local copied = fixture.record_copy()
  local ok, err = t.settle(selected.action:auxiliary("copy_path"))
  t.assert_false(ok)
  t.assert_true(err:find("directory is unavailable", 1, true) ~= nil)
  t.assert_nil(copied.filepaths)
  t.assert_false(selected.session:busy() or jobs.pending())
  t.assert_eq("copy", selected.session:mode())
end)

t:test("real directory read failures retry after permissions recover without a separate refresh", function()
  -- chmod cannot deny reads to root or provide the same contract on Windows.
  if stl.env.IS_WIN or vim.uv.getuid() == 0 then t.skip("chmod cannot deny directory reads to root or on Windows") end
  local selected = selected_directory()
  local session, dirpath = selected.session, selected.path .. "/dir"
  make_pending(selected)
  t:defer(function()
    assert(vim.uv.fs_chmod(dirpath, 448))
  end)
  assert(vim.uv.fs_chmod(dirpath, 0))
  local copied = fixture.record_copy()
  for _ = 1, 2 do
    local before = session.data:source():revision()
    local future = selected.action:auxiliary("copy_path")
    t.wait_until(function()
      return future:is_done() and not session.data:native():is_busy()
    end, 10000)
    t.assert_true(future:is_failed(), "unreadable children must fail without partial output")
    t.assert_nil(copied.filepaths)
    t.assert_false(session:busy() or jobs.pending())
    t.assert_eq("copy", session:mode())
    local node = session.data:source():node(selected.directory)
    t.assert_eq("error", node.load_state)
    t.assert_true(node.error.message:find("PermissionDenied", 1, true) ~= nil)
    t.assert_true(before ~= session.data:source():revision(), "the explicit action reused a cached read error")
  end

  -- A full directory remains a valid path source even with an unreadable children slot.
  await(session.state:select_node({ selected.directory }, true))
  local before = session.data:source():revision()
  await(selected.action:auxiliary("copy_path"))
  t.assert_same({ dirpath }, copied.filepaths)
  t.assert_eq(before, session.data:source():revision())
  t.assert_eq("error", session.data:source():node(selected.directory).load_state)
  make_pending(selected)
  copied.filepaths = nil

  assert(vim.uv.fs_chmod(dirpath, 448))
  await(selected.action:auxiliary("copy_path"))
  t.assert_same({ dirpath .. "/b", dirpath .. "/c" }, copied.filepaths)
  t.assert_false(session:busy() or jobs.pending())
  t.assert_eq("copy", session:mode())
end)

t:test("pending selection is locked before its acquisition reply reaches Lua", function()
  local selected = selected_directory()
  make_pending(selected)
  local state = selected.session.state
  local pending, resolve = stl.c.Future.new_with_resolver()
  local waiting = false
  fixture.interject({ "Locked" }, function()
    waiting = true
    Session.await(pending)
  end)
  local copied = fixture.record_copy()
  local future = selected.action:auxiliary("copy_path")
  t.wait_until(function()
    return waiting
  end, 10000)
  t.assert_eq("Busy", t.await(state:clear_selection()).error.code)
  resolve(true)
  await(future)
  t.assert_same({ selected.path .. "/dir/b", selected.path .. "/dir/c" }, copied.filepaths)
  t.assert_eq("copy", selected.session:mode())
  t.assert_false(selected.session:busy() or jobs.pending())
end)

t:test("a selection change queued before acquisition follows owner order", function()
  local selected = selected_directory()
  make_pending(selected)
  local session, state = selected.session, selected.session.state
  local native = session.native
  local cursor = session:cursor(selected.view):path()
  local cleared
  local restore = t:patch_table(session, "native", {
    prepare_selection = function()
      cleared = state:clear_selection()
      return native:prepare_selection()
    end,
  })
  local copied = fixture.record_copy()
  await(selected.action:auxiliary("copy_path"))
  restore()
  await(cleared)
  t.assert_same({ cursor }, copied.filepaths)
  t.assert_eq(0, await(state:inspect_selection()).subtree_roots:len())
  t.assert_false(session:busy() or jobs.pending())
end)

t:test("cancel and disposal retain acquisition ownership until a late lock is released", function()
  for _, before_submit in ipairs({ false, true }) do
    for _, dispose in ipairs({ false, true }) do
      local selected = selected_directory()
      make_pending(selected)
      local session, state = selected.session, selected.session.state
      local pending, resolve = stl.c.Future.new_with_resolver()
      local token
      local restore_wait = fixture.interject({ "Locked" }, function(reply)
        token = reply.token
        if not before_submit then Session.await(pending) end
      end)
      ---@return nil
      local function cancel()
        if dispose then
          session:dispose()
        else
          jobs.cancel(session)
        end
      end
      local restore_native
      if before_submit then
        local native = session.native
        restore_native = t:patch_table(session, "native", {
          prepare_selection = function()
            restore_native()
            cancel()
            return native:prepare_selection()
          end,
        })
      end
      local copied = fixture.record_copy()
      local future = selected.action:auxiliary("copy_path")
      if not before_submit then
        t.wait_until(function()
          return token ~= nil
        end, 10000)
        cancel()
        t.assert_true(session.preparing and jobs.pending())
        t.assert_true(state:status().locked)
        t.assert_true(session.state == state)
        resolve(true)
      end
      await(future)
      restore_wait()
      t.assert_nil(copied.filepaths)
      t.assert_true(token ~= nil)
      t.assert_false(state:status().locked or jobs.pending())
      t.assert_nil(session._preparation)
      if dispose then
        t.assert_nil(session.data)
      else
        local current = await(treeview.lock_selection(state))
        t.assert_eq("Stale", t.await(Task.new(state, token):unlock()).error.code)
        t.assert_true(state:status().locked)
        await(current:unlock())
        t.assert_eq("copy", session:mode())
      end
    end
  end
end)

t:test("closing or disposing the originating pane suppresses a delayed action", function()
  for _, dispose in ipairs({ false, true }) do
    local selected = selected_directory()
    make_pending(selected)
    local pending, resolve = stl.c.Future.new_with_resolver()
    local waiting = false
    local restore = t:patch_table(Task, "prepare_sources", function()
      waiting = true
      return pending
    end)
    local copied = fixture.record_copy()
    local future = selected.action:auxiliary("copy_path")
    t.wait_until(function()
      return waiting
    end, 10000)
    if dispose then
      selected.session:dispose()
    else
      selected.view._closed = true
    end
    restore()
    resolve({ kind = "Pending" })
    await(future)
    t.assert_nil(copied.filepaths)
    t.assert_false(jobs.pending())
    if dispose then
      t.assert_nil(selected.session.data)
    else
      t.assert_false(selected.session:busy())
      t.assert_eq("copy", selected.session:mode())
    end
  end
end)

t:test("read-only selection uses one snapshot across unrelated source updates", function()
  local widget, path = fixture.file_and_branch()
  local session = widget:context()
  await(widget:action():mark("copy"))
  fixture.idle(widget)
  fixture.write(path .. "/branch/new")
  local changed = false
  fixture.interject({ "Inspected", "Ready" }, function(reply)
    changed = true
    Session.await(session.data:resolve(path .. "/branch/new"))
    t.assert_true(reply.revisions.data ~= session.data:source():revision())
  end)
  local copied = fixture.record_copy()
  await(widget:action():auxiliary("copy_path"))
  t.assert_true(changed)
  t.assert_same({ path .. "/a" }, copied.filepaths)
  t.assert_false(session:busy())
end)

t:test("complete read-only selection coexists with an active job", function()
  local widget, path = fixture.file_and_branch()
  local session, view = widget:context()
  fixture.write(path .. "/branch/a")
  local target = await(session.data:resolve(path .. "/branch"))
  await(widget:action():mark("copy"))
  local confirming = false
  t:patch_table(vim.ui, "input", function()
    confirming = true
  end)
  local job = await(session:operate(view, { kind = "paste", target = target }))
  t.wait_until(function()
    return confirming
  end, 10000)
  local copied = fixture.record_copy()
  await(widget:action():auxiliary("copy_path"))
  t.assert_same({ path .. "/a" }, copied.filepaths)
  t.assert_true(session.job == job)
  t.assert_nil(session._preparation)
  t.assert_true(session.state:status().locked)
  jobs.cancel(session)
  fixture.idle(widget)
end)

t:test("cancelling a complete inspection discards its late snapshot without a task", function()
  local widget = fixture.file_and_branch()
  local session = widget:context()
  await(widget:action():mark("copy"))
  local pending, resolve = stl.c.Future.new_with_resolver()
  local waiting = false
  fixture.interject({ "Inspected" }, function()
    waiting = true
    Session.await(pending)
  end)
  local copied = fixture.record_copy()
  local future = widget:action():auxiliary("copy_path")
  t.wait_until(function()
    return waiting
  end, 10000)
  t.assert_false(session.state:status().locked)
  jobs.cancel(session)
  resolve(true)
  await(future)
  t.assert_nil(copied.filepaths)
  t.assert_false(session:busy() or jobs.pending())
end)

t:run()

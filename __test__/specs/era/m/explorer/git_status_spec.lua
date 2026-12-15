local t = require("__test__.support.harness").new()
local fixture = require("__test__.specs.era.m.explorer._support.explorer").new(t)
local await = fixture.await
local git = require("__test__.support.git")
local Git = require("era.m.git.state")

---@param widget                        era.m.explorer.Widget
---@param name                          string
---@return yoz.ux.filetree.IAnnotation|nil
local function annotation(widget, name)
  local _, view = widget:context()
  local frame, cache = view:frame(), view._filetree_annotations
  if not cache or cache.frame ~= frame:id() then
    return nil
  end
  for row, label in ipairs(frame:rows(1, frame:header().row_count).labels) do
    if label == name then
      return cache.rows[row - cache.first + 1]
    end
  end
  return nil
end

t:test("real Git queries and OS watch update staged, modified, untracked and ignored rows", function()
  local path = git.repo(t)
  for _, name in ipairs({ "a.lua", "b.lua", "c.lua" }) do
    fixture.write(path .. "/" .. name)
  end
  vim.fn.writefile({ "b.lua" }, path .. "/.gitignore")
  git.run(path, { "add", "a.lua", ".gitignore" })
  t:patch_table(dot.path, "is_git_repo", function()
    return true
  end)
  Git.setup()
  t:defer(function()
    vim.api.nvim_del_augroup_by_name("DotModuleGitState")
  end)
  local widget = fixture.widget(path, { o_flag_hidden = stl.c.Observable.from_value(false) })
  local session, view = widget:context()
  local codes = yoz.git.codes
  t.wait_until(function()
    local a, b, c = annotation(widget, "a.lua"), annotation(widget, "b.lua"), annotation(widget, "c.lua")
    return a
      and b
      and c
      and bit.band(a.git, codes.A) ~= 0
      and bit.band(b.git, codes["!"]) ~= 0
      and bit.band(c.git, codes["?"]) ~= 0
      and session.data:watch_status().directories > 0
  end, 10000, "initial Git query and ignore preload did not reach the Explorer")
  local generation = Git.o_refreshed:snapshot().generation
  vim.fn.writefile({ "external change" }, path .. "/a.lua")
  assert(vim.uv.fs_rename(path .. "/c.lua", path .. "/renamed.lua"))
  t.wait_until(function()
    local a, renamed = annotation(widget, "a.lua"), annotation(widget, "renamed.lua")
    return a
      and renamed
      and a.staged
      and a.unstaged
      and bit.band(a.git, codes.M) ~= 0
      and bit.band(renamed.git, codes["?"]) ~= 0
      and not annotation(widget, "c.lua")
      and Git.o_refreshed:snapshot().generation > generation
  end, 10000, "external filesystem changes must drive a real Git refresh")

  git.run(path, { "add", "a.lua" })
  await(Git.refresh_index())
  t.wait_until(function()
    local a = annotation(widget, "a.lua")
    return a and a.staged and not a.unstaged
  end, 10000)

  -- Returning from an external editor invalidates both positive and negative ignore entries.
  vim.fn.writefile({ "renamed.lua" }, path .. "/.gitignore")
  vim.api.nvim_exec_autocmds("FocusGained", {})
  t.wait_until(function()
    local b, renamed = annotation(widget, "b.lua"), annotation(widget, "renamed.lua")
    return b
      and renamed
      and bit.band(b.git, codes["!"]) == 0
      and bit.band(b.git, codes["?"]) ~= 0
      and bit.band(renamed.git, codes["!"]) ~= 0
  end, 10000)

  fixture.cursor(widget, path .. "/a.lua")
  await(widget:action():operate({ kind = "rename", name = "moved.lua" }))
  fixture.idle(widget)
  t.wait_until(function()
    local moved = annotation(widget, "moved.lua")
    return moved and bit.band(moved.git, codes["?"]) ~= 0 and not annotation(widget, "a.lua")
  end, 10000, "successful native IO must refresh actual Git status")
  local bufnr = view.bufnr
  widget:hide()
  t.wait_until(function()
    return session.data:watch_status().directories == 0 and not session.data:native():is_busy()
  end, 10000)
  t.assert_false(vim.api.nvim_buf_is_valid(bufnr))
  widget:dispose()
  await(Git.refresh())
  t.assert_eq(0, #fixture.messages, vim.inspect(fixture.messages))
end)

t:test(
  "expanding directories reads them without a Git refresh, while a file changed on disk still asks for one",
  function()
    local path = git.repo(t)
    for _, name in ipairs({ "a", "b", "c" }) do
      assert(vim.uv.fs_mkdir(path .. "/" .. name, 448))
      fixture.write(path .. "/" .. name .. "/file.lua")
    end
    t:patch_table(dot.path, "is_git_repo", function()
      return true
    end)
    local refreshes = 0 ---@type integer
    t:patch_table(Git, "refresh", function()
      refreshes = refreshes + 1
      return stl.c.Future.resolve()
    end)
    local widget = fixture.widget(path, { o_flag_hidden = stl.c.Observable.from_value(false) })
    local session, view = widget:context()
    t.wait_until(function()
      return session.data:watch_status().directories > 0 and session.data:native():is_settled()
    end, 10000)
    -- The watch can deliver the fixture's own events after it settles; their activity reaches Git with the next
    -- listing change. It delivers events in order, so once a directory created now is listed, they are consumed.
    assert(vim.uv.fs_mkdir(path .. "/sentinel", 448))
    t.wait_until(function()
      local frame = view:frame()
      return vim.list_contains(frame:rows(1, frame:header().row_count).labels, "sentinel")
        and session.data:native():is_settled()
    end, 10000, "a directory created on disk must be listed")
    refreshes = 0

    for _, name in ipairs({ "a", "b", "c" }) do
      local directory = await(session.data:resolve(path .. "/" .. name))
      await(session.state:set_expanded({ directory:node() }, true, false))
    end
    t.wait_until(function()
      return session.data:watch_status().directories > 3 and session.data:native():is_settled()
    end, 10000)
    vim.wait(300)
    t.assert_eq(0, refreshes, "Git refreshes from expanding three directories")

    fixture.write(path .. "/a/created.lua")
    t.wait_until(function()
      return refreshes > 0
    end, 10000, "a file created on disk")
  end
)

t:run()

require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local bootstrap = require("__test__.support.bootstrap")
local diffview = require("__test__.specs.era.m.diffview._support.diffview")
local fs = require("__test__.support.fs")
local git = require("__test__.support.git")
local action = require("era.m.diffview.view.commits.action")
local commits_view = require("era.m.diffview.view.commits.view")
local config = require("era.m.diffview.config")
local data = require("era.m.diffview.data")
local pane_commits = require("era.m.diffview.pane.commits")
local tree = require("era.m.diffview.pane.tree")
local treeview = require("__test__.specs.ux.treeview._support.treeview")

---A repository on main whose history is `messages`, oldest first, each commit editing f.txt; Diffview reads it as the
---workspace for the rest of the case.
---@param messages                      string[]
---@return string root
local function history(messages)
  local root = diffview.workspace(t, git.repo(t, { "-b", "main" }))
  local stream = {} ---@type string[]
  for i, message in ipairs(messages) do
    local content = tostring(i) .. "\n"
    vim.list_extend(stream, {
      "commit refs/heads/main",
      "mark :" .. i,
      string.format("committer Test <test@example.com> %d +0000", 1700000000 + i),
      "data " .. #message,
      message,
    })
    if i > 1 then stream[#stream + 1] = "from :" .. (i - 1) end
    vim.list_extend(stream, { "M 100644 inline f.txt", "data " .. #content, content })
  end
  git.run(root, { "fast-import", "--quiet" }, table.concat(stream, "\n") .. "\n")
  git.run(root, { "reset", "-q", "--hard", "main" })
  return root
end

---Counts tabline refreshes for the rest of the case.
---@return { count: integer }
local function count_dirty()
  local dirty = { count = 0 }
  t:patch_table(dot.state.status.dirtier_tabline, "mark_dirty", function()
    dirty.count = dirty.count + 1
  end)
  return dirty
end

---Records the last row identity the commits tree is asked to focus.
---@param session                       era.m.diffview.CommitsSession
---@return { key: string|nil }
local function record_tree_focus(session)
  local focus = { key = nil }
  local owner = session.state:get_tree("commits")
  local focus_key = owner.focus_key
  t:patch_table(owner, "focus_key", function(self, key, ...)
    focus.key = key
    return focus_key(self, key, ...)
  end)
  return focus
end

---Answers the search prompt with `answers`, in order.
---@param answers                       string[]
---@return nil
local function answer_search(answers)
  t:patch_table(vim.ui, "input", function(opts, callback)
    t.assert_eq("Commit hash or message: ", opts.prompt, "search prompt")
    callback(table.remove(answers, 1))
  end)
end

---A layout 5 session on `diffview.repository`, its filetree listing the files of the only commit and focused on
---`path`.
---@param path                          string
---@return era.m.diffview.CommitsSession session, era.m.diffview.ICommit commit
local function filetree_at(path)
  diffview.repository(t)
  local session = diffview.open_log(t, { layout = 5 })
  local commit = session.state:get_commits()[1]
  action.__select_commit_for_filetree__(session, commit)
  local lyt = session.layout
  local row = nil ---@type integer|nil
  t.wait_until(function()
    for lnum = 1, vim.api.nvim_buf_line_count(lyt.filetree_bufnr) do
      local item = tree.item(lyt.filetree_bufnr, lnum)
      if item and item.entry and item.entry.filepath == path then
        row = lnum
        return true
      end
    end
    return false
  end, 10000, "the filetree row of " .. path)
  vim.api.nvim_set_current_win(lyt.filetree_winnr)
  vim.api.nvim_win_set_cursor(lyt.filetree_winnr, { assert(row), 0 })
  return session, commit
end

-- Git removes a file before it writes the restored version, so a poll can find it missing for a moment.
---@param path                          string
---@return string[]|nil
local function restored_lines(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  return ok and lines or nil
end

-- Waits for the expansion of `commit` to finish. One left running could expand the commit again after the case has
-- collapsed it, or outlive the case that started it.
---@param session                       era.m.diffview.CommitsSession
---@param commit                        era.m.diffview.ICommit
---@return nil
local function expand(session, commit)
  t.await(stl.async.run_future(action.__expand_commit__, session, commit))
end

-- A suite process never reports CursorMoved, so the Treeview never observes a window cursor that a case sets, and each
-- publication puts back the cursor row of its Frame. A case moves the cursor of Commits through the Treeview and waits
-- for the Frame that shows it, since an accepted cursor is not yet a published one.
---@param session                       era.m.diffview.CommitsSession
---@param lnum                          integer
---@return nil
local function commits_cursor(session, lnum)
  local owner = session.state:get_tree("commits")
  treeview.await(owner.view:set_cursor(lnum))
  treeview.await(owner:ready())
  t.assert_eq(lnum, vim.api.nvim_win_get_cursor(session.layout.commits_winnr)[1], "window cursor once ready")
end

-- Once Git has written the file, a restore reports and then refreshes Commits, which collapses every commit. A case
-- waits for that refresh: the harness releases the session when the case returns, and a refresh still running would
-- carry into the next case.
---@return fun(): integer finished The restores whose refresh has finished, in order.
local function count_restores()
  local infos = {} ---@type table[]
  local info = stl.reporter.info
  t:patch_table(stl.reporter, "info", function(options)
    infos[#infos + 1] = options
    return info(options)
  end)
  local done = {} ---@type table<integer, boolean>
  local refresh = action.refresh
  t:patch_table(action, "refresh", function(...)
    local restores = 0 ---@type integer
    for _, report in ipairs(infos) do
      if report.subject == "restore_file" then restores = restores + 1 end
    end
    local applied = refresh(...)
    done[restores] = true
    return applied
  end)
  return function()
    local finished = 0 ---@type integer
    while done[finished + 1] do
      finished = finished + 1
    end
    return finished
  end
end

t:test("commit details popup opens above a trigger near the bottom", function()
  local anchor_row = vim.o.lines - 3 ---@type integer
  action.__show_commit_popup__("abc123", { "commit abc123", "Author: Alice" }, {
    row = anchor_row,
    col = 1,
  })

  local popup_winnr = vim.api.nvim_get_current_win() ---@type integer
  t:defer(function()
    if vim.api.nvim_win_is_valid(popup_winnr) then vim.api.nvim_win_close(popup_winnr, true) end
  end)
  local config = vim.api.nvim_win_get_config(popup_winnr)
  t.assert_eq("editor", config.relative, "editor-relative captured position")
  t.assert_eq(anchor_row - config.height - 2, config.row, "popup above trigger row")
  t.assert_true(config.row ~= math.floor((vim.o.lines - config.height) / 2), "popup is not centered")
end)

t:test("goto file opens a literal path in the existing tab", function()
  -- Defined, `$NVIM_TEST_EX` names another path wherever an Ex entry expands it.
  local previous = vim.env.NVIM_TEST_EX
  vim.env.NVIM_TEST_EX = "expanded"
  t:defer(function()
    vim.env.NVIM_TEST_EX = previous
  end)
  local relative = "folder#78/100% $NVIM_TEST_EX done.txt"
  local root = diffview.committed(t, { [relative] = { "literal" } })
  local target_tabnr = vim.api.nvim_get_current_tabpage()
  local session = diffview.open_log(t, { layout = 4 })
  session.state:set_current_entry({ filepath = relative, status = "A" })

  action.goto_file(session)
  local bufnr = vim.api.nvim_get_current_buf()
  t:defer(function()
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end)
  t.assert_eq(target_tabnr, vim.api.nvim_get_current_tabpage(), "existing tab")
  local filepath = assert(vim.uv.fs_realpath(root .. "/" .. relative)) ---@type string
  t.assert_eq(vim.uri.from_fname(filepath), vim.uri.from_buf(bufnr), "literal filepath")
end)

t:test("goto file in a new tab opens a literal path in a normal tab of its own", function()
  local relative = "folder#78/100% done.txt"
  local root = diffview.committed(t, { [relative] = { "literal" } })
  diffview.normal_tab(t)
  local session = diffview.open_log(t, { layout = 4 })
  session.state:set_current_entry({ filepath = relative, status = "A" })

  local tabnr, added, bufnr = diffview.open_file(t, function()
    action.goto_file_tab(session)
  end)
  t.assert_true(added, "neither the Diffview tab nor an earlier normal tab")
  t.assert_eq(stl.e.TabTypeEnum.NORMAL, vim.t[tabnr].tabtype, "a normal tab")
  local filepath = assert(vim.uv.fs_realpath(root .. "/" .. relative)) ---@type string
  t.assert_eq(vim.uri.from_fname(filepath), vim.uri.from_buf(bufnr), "literal filepath")
end)

t:test("reveal expands and focuses the active file, then hides Commits", function()
  diffview.repository(t)
  local session = diffview.open_log(t, { layout = 3 })
  local state = session.state
  local commit = state:get_commits()[1]
  -- The active file is one of the commit's files, as opening it from Commits leaves it.
  expand(session, commit)
  t.assert_true(commit.files ~= nil, "the expansion loaded the commit's files")
  state:collapse_commit(commit.hash)
  local entry = nil ---@type era.m.diffview.IFileEntry|nil
  for _, file in ipairs(commit.files) do
    if file.filepath == "a.txt" then entry = file end
  end
  state:set_current_commit(commit)
  state:set_current_entry(assert(entry))
  local focus = record_tree_focus(session)
  local sbs_winnr = assert(session.layout.sbs_left_winnr)
  vim.api.nvim_set_current_win(sbs_winnr)

  action.reveal(session)
  local commits_winnr = assert(session.layout.commits_winnr)
  t.wait_until(function()
    return focus.key == tree.key("commit:" .. commit.hash, "a.txt", false)
  end, 10000, "active file cursor identity")
  t.assert_true(session.state:is_commit_expanded(commit.hash), "active commit expanded")
  t.assert_eq(commits_winnr, vim.api.nvim_get_current_win(), "Commits focused")

  action.reveal(session)
  t.assert_true(vim.api.nvim_tabpage_is_valid(session.tabnr), "tab remains valid")
  t.assert_nil(session.layout.commits_winnr, "Commits hidden")
  t.assert_eq(sbs_winnr, vim.api.nvim_get_current_win(), "SBS retained")
end)

t:test("search jumps across pages and selects the matching commit", function()
  local messages = {} ---@type string[]
  for i = 1, 151 do
    messages[i] = "commit " .. i
  end
  -- The log lists the newest first, so the 49th commit is the 103rd entry.
  messages[49] = "target"
  history(messages)
  local session = diffview.open_log(t, { layout = 4, path = "f.txt" })
  local state = session.state
  local first = state:get_commits()[1]
  state:expand_commit(first.hash)
  state:set_current_entry({ filepath = "stale.lua", status = "M" })
  local found, fetched = nil, nil ---@type table|nil, table|nil
  local find_log_commit, fetch_log_page = data.find_log_commit, data.fetch_log_page
  t:patch_table(data, "find_log_commit", function(query, path_filter, ...)
    found = { query = query, path_filter = path_filter }
    return find_log_commit(query, path_filter, ...)
  end)
  t:patch_table(data, "fetch_log_page", function(page, per_page, ...)
    fetched = { page = page, per_page = per_page }
    return fetch_log_page(page, per_page, ...)
  end)
  local dirty = count_dirty()
  local focus = record_tree_focus(session)
  local errors = bootstrap.with_reporter(t).error
  answer_search({ "  target  " })

  action.search_commit(session)
  t.wait_until(function()
    return dirty.count > 0
  end, 10000, "the search result")

  local target = assert(state:get_current_commit(), "current commit")
  t.assert_eq("target", assert(found).query, "trimmed query")
  t.assert_eq("f.txt", assert(found).path_filter, "path filter")
  t.assert_eq(2, assert(fetched).page, "target page")
  t.assert_eq(100, assert(fetched).per_page, "page size")
  t.assert_eq(2, state:get_commits_page(), "state page")
  t.assert_eq(151, state:get_commits_total(), "state total")
  t.assert_eq("target", target.message, "current commit")
  t.assert_nil(state:get_current_entry(), "stale entry")
  t.assert_false(state:is_commit_expanded(first.hash), "expanded commits")
  t.assert_eq(3, state:get_lnum_present(), "present line")
  t.assert_eq("commit:" .. target.hash, focus.key, "cursor identity")
  t.assert_eq(1, dirty.count, "tabline refresh")
  t.settle(session.state:get_tree("commits"):ready())
  t.assert_same({}, errors, "no errors")
end)

t:test("search keeps only the latest overlapping result", function()
  history({ "first", "second" })
  local session = diffview.open_log(t, { layout = 4 })
  local settled = 0
  local find_log_commit = data.find_log_commit
  t:patch_table(data, "find_log_commit", function(query, ...)
    if query == "first" then
      -- A newer search starts while this one is in flight.
      action.search_commit(session)
    end
    local match, err = find_log_commit(query, ...)
    settled = settled + 1
    return match, err
  end)
  local dirty = count_dirty()
  answer_search({ "first", "second" })

  action.search_commit(session)
  t.wait_until(function()
    return settled == 2 and dirty.count > 0
  end, 10000, "both searches")
  t.drain()

  t.assert_eq("second", session.state:get_current_commit().message, "latest current commit")
  t.assert_eq(2, session.state:get_commits_total(), "latest total")
  t.assert_eq(1, dirty.count, "single committed result")
end)

t:test("search reports a missing commit without changing pages", function()
  diffview.repository(t)
  local session = diffview.open_log(t, { layout = 4 })
  session.state:request_commits_page(2)
  local reports = bootstrap.with_reporter(t).warn
  local fetches = 0
  local fetch_log_page = data.fetch_log_page
  t:patch_table(data, "fetch_log_page", function(...)
    fetches = fetches + 1
    return fetch_log_page(...)
  end)
  local dirty = count_dirty()
  answer_search({ "missing" })

  action.search_commit(session)
  t.wait_until(function()
    return #reports > 0
  end, 10000, "the report")

  t.assert_eq(1, #reports, "warning count")
  t.assert_eq('No commit matched "missing".', reports[1].message, "warning message")
  t.assert_eq(1, session.state:get_commits_page(), "applied page restored")
  t.assert_eq(0, fetches, "page fetch")
  t.assert_eq(0, dirty.count, "tabline refresh")
end)

t:test("rapid page commands preserve every requested step", function()
  diffview.repository(t)
  local session = diffview.open_log(t, { layout = 4 })
  local state = session.state
  state:set_commits_total(300)
  local first = state:get_commits()[1]
  -- Expansion state is the Frame the native owner publishes: an expansion of a log not yet rendered is dropped, and
  -- one not yet published reads as collapsed. The case starts from an expansion that has taken effect.
  treeview.await(state:get_tree("commits"):ready())
  state:expand_commit(first.hash)
  t.wait_until(function()
    return state:is_commit_expanded(first.hash)
  end, 5000, "the expanded commit")
  local pending = {} ---@type function[]
  t:patch_table(stl.async, "run", function(callback)
    pending[#pending + 1] = callback
  end)

  action.next_page(session)
  action.next_page(session)

  t.assert_eq(3, state:get_commits_page(), "requested page")
  t.assert_eq(2, #pending, "page requests")
  t.wait_until(function()
    return not state:is_commit_expanded(first.hash)
  end, 5000, "page commands collapse the expanded commits")
end)

t:test("the present sign follows its commit below an expanding commit", function()
  history({ "base", "second" })
  local session = diffview.open_log(t, { layout = 4 })
  local state, bufnr = session.state, assert(session.layout.commits_bufnr)
  local owner = state:get_tree("commits")
  diffview.await_rows(t, owner, 2)
  local newest = state:get_commits()[1]
  action.goto_next_commit(session)
  t.wait_until(function()
    return vim.deep_equal({ 2 }, diffview.sign_rows(bufnr))
  end, 5000, "the sign on the base commit")

  expand(session, newest)
  diffview.await_rows(t, owner, 3)
  t.wait_until(function()
    return vim.deep_equal({ 3 }, diffview.sign_rows(bufnr))
  end, 5000, "the sign on the base commit below the file of the newest")
  t.assert_eq(3, state:get_lnum_present(), "present line")
end)

t:test("the present sign leaves the pages without its commit", function()
  history({ "base", "second" })
  t:patch_table(config, "COMMITS_PER_PAGE", 1)
  local session = diffview.open_log(t, { layout = 4 })
  local state, bufnr = session.state, assert(session.layout.commits_bufnr)
  local newest = assert(state:get_current_commit())
  t.wait_until(function()
    return vim.deep_equal({ 1 }, diffview.sign_rows(bufnr))
  end, 5000, "the sign on the newest commit")

  action.next_page(session)
  t.wait_until(function()
    return state:get_commits()[1].hash ~= newest.hash and #diffview.sign_rows(bufnr) == 0
  end, 5000, "no sign on the page of the base commit")
  t.assert_eq(newest.hash, assert(state:get_current_commit()).hash, "current commit")

  action.prev_page(session)
  t.wait_until(function()
    return state:get_commits()[1].hash == newest.hash and vim.deep_equal({ 1 }, diffview.sign_rows(bufnr))
  end, 5000, "the sign back on the newest commit")
end)

t:test("the present sign comes back to its commit row written again in place", function()
  local root = history({ "base", "second" })
  local session = diffview.open_log(t, { layout = 4 })
  local bufnr = assert(session.layout.commits_bufnr)
  diffview.await_rows(t, session.state:get_tree("commits"), 2)
  action.goto_next_commit(session)
  t.wait_until(function()
    return vim.deep_equal({ 2 }, diffview.sign_rows(bufnr))
  end, 5000, "the sign on the base commit")
  local row = vim.api.nvim_buf_get_lines(bufnr, 1, 2, false)[1]

  -- A much larger newest commit widens the line count column, so the base commit is written again on its row.
  local lines = {} ---@type string[]
  for index = 1, 100 do
    lines[index] = tostring(index)
  end
  fs.write(root .. "/f.txt", lines)
  git.run(root, { "commit", "-q", "-a", "--amend", "--no-edit" })
  t.assert_true(t.await(stl.async.run_future(action.refresh, session)), "refreshed")
  t.wait_until(function()
    return vim.api.nvim_buf_get_lines(bufnr, 1, 2, false)[1] ~= row
  end, 5000, "the base commit written again")
  t.wait_until(function()
    return vim.deep_equal({ 2 }, diffview.sign_rows(bufnr))
  end, 5000, "the sign back on the base commit")
end)

t:test("commit pane directories toggle independently and copy their displayed path", function()
  local root = diffview.committed(t, { ["lua/era/a.lua"] = { "a" }, ["lua/era/b.lua"] = { "b" } })
  local session = diffview.open_log(t, { layout = 4 })
  local commit = session.state:get_commits()[1]
  local lyt = session.layout
  expand(session, commit)
  local row, directory = nil, nil ---@type integer|nil, table|nil
  t.wait_until(function()
    for lnum = 1, vim.api.nvim_buf_line_count(lyt.commits_bufnr) do
      local item = pane_commits.get_item_at_line(lyt.commits_bufnr, lnum)
      if item and item.type == "directory" then
        row, directory = lnum, item
        return true
      end
    end
    return false
  end, 10000, "the directory row")
  vim.api.nvim_set_current_win(lyt.commits_winnr)
  commits_cursor(session, assert(row))

  local operations = {} ---@type string[]
  for name, label in pairs({
    toggle_commit_dir = "toggle",
    collapse_commit_dir = "collapse",
    expand_commit_dir = "expand",
  }) do
    local original = session.state[name]
    t:patch_table(session.state, name, function(self, hash, uuid)
      operations[#operations + 1] = label .. ":" .. hash .. ":" .. uuid
      return original(self, hash, uuid)
    end)
  end
  local renders = 0
  local render_commits = commits_view.render_commits
  t:patch_table(commits_view, "render_commits", function(...)
    renders = renders + 1
    return render_commits(...)
  end)
  local copied = nil ---@type table|nil
  t:patch_table(era.fn, "select_copy_filepath", function(opts)
    copied = opts
  end)

  local key = commit.hash .. ":" .. assert(directory).uuid
  ---@param collapsed                   boolean
  ---@return nil
  local function settle(collapsed)
    t.wait_until(function()
      return session.state:is_commit_dir_collapsed(commit.hash, directory.uuid) == collapsed
    end, 5000)
  end
  action.select(session)
  settle(true)
  action.expand_or_select(session)
  settle(false)
  action.collapse_or_parent(session)
  settle(true)
  action.copy_filepath(session)

  t.assert_eq("toggle:" .. key, operations[1], "select toggles directory")
  t.assert_eq("expand:" .. key, operations[2], "expand action")
  t.assert_eq("collapse:" .. key, operations[3], "collapse action")
  t.assert_eq(0, renders, "native directory expansion preserves the producer")
  local copy_opts = assert(copied)
  t.assert_eq(root .. "/lua/era", copy_opts.filepath, "displayed directory path")
  t.assert_eq("cursor", copy_opts.relative, "copy picker anchor")
end)

t:test("restore writes back the bytes of the commit, CRLF and binary content included", function()
  local root = diffview.committed(t, { ["seed.txt"] = { "seed" } })
  local files = { ["crlf.txt"] = "a\r\nb\r\nlast", ["blob.bin"] = "\0\1\r\n\n\255end" } ---@type table<string, string>
  for path, bytes in pairs(files) do
    fs.write(root .. "/" .. path, bytes)
  end
  git.commit(root, "bytes")
  for path in pairs(files) do
    fs.write(root .. "/" .. path, "changed\n")
  end
  t:patch_table(vim.ui, "select", function(_, _, on_choice)
    on_choice("Yes")
  end)

  local session = diffview.open_log(t, { layout = 4 })
  local finished = count_restores()
  local head = vim.trim(git.run(root, { "rev-parse", "HEAD" }))
  local lyt = session.layout
  for path, bytes in pairs(files) do
    -- The refresh after a restore collapses every commit, so each file needs the commit expanded again.
    local commit = nil ---@type era.m.diffview.ICommit|nil
    for _, candidate in ipairs(session.state:get_commits()) do
      if candidate.hash == head then commit = candidate end
    end
    expand(session, assert(commit))
    local row = nil ---@type integer|nil
    t.wait_until(function()
      for lnum = 1, vim.api.nvim_buf_line_count(lyt.commits_bufnr) do
        local item = pane_commits.get_item_at_line(lyt.commits_bufnr, lnum)
        if item and item.entry and item.entry.filepath == path then
          row = lnum
          return true
        end
      end
      return false
    end, 10000, "the row of " .. path)
    vim.api.nvim_set_current_win(lyt.commits_winnr)
    commits_cursor(session, assert(row))

    local restored = finished()
    action.restore_file(session)
    t.wait_until(function()
      -- Git replaces the file, which can be missing for a moment.
      local file = io.open(root .. "/" .. path, "rb")
      if not file then return false end
      local content = file:read("*a")
      file:close()
      return content == bytes
    end, 10000, path .. " restored byte for byte")
    t.wait_until(function()
      return finished() > restored
    end, 10000, "the restore of " .. path .. " refreshes Commits")
  end
  t.assert_eq("", git.run(root, { "status", "--porcelain" }), "worktree and index match the commit")
end)

t:test("Enter on a file of the filetree shows its diff beside Commits in layout 2", function()
  local session, commit = filetree_at("a.txt")

  action.view_diff(session)

  t.assert_eq(2, session.layout.layout_type, "layout 2")
  t.assert_true(session.state:get_current_commit() == commit, "the commit the filetree shows")
  t.assert_eq("a.txt", session.state:get_current_entry().filepath, "the current file")
  t.wait_until(function()
    local winnr = session.layout.sbs_right_winnr
    return winnr ~= nil
      and vim.api.nvim_win_is_valid(winnr)
      and vim.deep_equal(
        { "one", "two", "three" },
        vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(winnr), 0, -1, false)
      )
  end, 10000, "the file of the commit on the right")
end)

t:test("restore on a file of the filetree takes the version of the commit it shows", function()
  t:patch_table(vim.ui, "select", function(_, _, on_choice)
    on_choice("Yes")
  end)
  local session = filetree_at("a.txt")
  local path = dot.path.workspace() .. "/a.txt"
  local finished = count_restores()

  action.restore_file(session)

  t.wait_until(function()
    return vim.deep_equal({ "one", "two", "three" }, restored_lines(path))
  end, 10000, "a.txt restored")
  t.wait_until(function()
    return finished() == 1
  end, 10000, "the restore refreshes Commits")
end)

t:test("restore waits behind the index writes queued before it", function()
  t:patch_table(vim.ui, "select", function(_, _, on_choice)
    on_choice("Yes")
  end)
  local session = filetree_at("a.txt")
  local root = dot.path.workspace()
  local release = nil ---@type (fun(result: any): nil)|nil
  era.m.git.index.run(root, function(resolve)
    release = resolve
  end)
  t:defer(function()
    if release then release(nil) end
  end)

  local finished = count_restores()
  action.restore_file(session)
  -- An observation window: the restore must not reach Git while an earlier writer holds the index.
  vim.wait(300)
  t.assert_same({ "one", "TWO", "three" }, vim.fn.readfile(root .. "/a.txt"), "waits for the queued writer")

  local finish = assert(release)
  release = nil
  finish(nil)
  t.wait_until(function()
    return vim.deep_equal({ "one", "two", "three" }, restored_lines(root .. "/a.txt"))
  end, 10000, "restored once the writer finishes")
  t.wait_until(function()
    return finished() == 1
  end, 10000, "the restore refreshes Commits")
end)

for _, history_of_file in ipairs({ false, true }) do
  t:test(
    string.format("l on an expanded commit %s", history_of_file and "selects it in File History" or "stays put"),
    function()
      diffview.committed(t, { ["lua/era/a.lua"] = { "a" } })
      local session = diffview.open_log(t, { layout = 4, path = history_of_file and "lua/era/a.lua" or nil })
      local commit = session.state:get_commits()[1]
      local lyt = session.layout
      expand(session, commit)
      vim.api.nvim_set_current_win(lyt.commits_winnr)
      local row ---@type integer|nil
      for lnum = 1, vim.api.nvim_buf_line_count(lyt.commits_bufnr) do
        local item = pane_commits.get_item_at_line(lyt.commits_bufnr, lnum)
        if item and item.type == "commit" and item.commit.hash == commit.hash then
          row = lnum
          break
        end
      end
      commits_cursor(session, assert(row))
      local selected = 0
      t:patch_table(action, "select", function()
        selected = selected + 1
      end)
      action.expand_or_select(session)
      t.assert_eq(history_of_file and 1 or 0, selected)
      t.assert_true(session.state:is_commit_expanded(commit.hash))
    end
  )
end

t:test("l expands a commit or directory and selects a file, and h collapses it or goes to the parent", function()
  diffview.committed(t, { ["lua/era/a.lua"] = { "a" }, ["lua/era/b.lua"] = { "b" } })
  local session = diffview.open_log(t, { layout = 4 })
  local commit = session.state:get_commits()[1]
  local lyt = session.layout
  expand(session, commit)
  vim.api.nvim_set_current_win(lyt.commits_winnr)
  ---Waits for the first row of `kind` and puts the cursor on it.
  ---@param kind                        "commit"|"directory"|"file"
  ---@return table item
  local function cursor_on(kind)
    local found, row = nil, nil ---@type table|nil, integer|nil
    t.wait_until(function()
      for lnum = 1, vim.api.nvim_buf_line_count(lyt.commits_bufnr) do
        local item = pane_commits.get_item_at_line(lyt.commits_bufnr, lnum)
        if item and item.type == kind then
          found, row = item, lnum
          return true
        end
      end
      return false
    end, 10000, "a " .. kind .. " row")
    commits_cursor(session, assert(row))
    return assert(found)
  end
  ---@return string|nil
  local function cursor_kind()
    local item = pane_commits.get_item_at_line(lyt.commits_bufnr, vim.api.nvim_win_get_cursor(lyt.commits_winnr)[1])
    return item and item.type
  end

  local directory = cursor_on("directory")
  action.collapse_or_parent(session)
  t.wait_until(function()
    return session.state:is_commit_dir_collapsed(commit.hash, directory.uuid)
  end, 5000, "h collapses the directory")
  action.collapse_or_parent(session)
  t.assert_eq("commit", cursor_kind(), "h on a collapsed directory goes to its commit")
  t.wait_until(function()
    return not session.state:is_commit_expanded(commit.hash)
  end, 5000, "h on a collapsed directory collapses its commit")
  action.expand_or_select(session)
  t.wait_until(function()
    return session.state:is_commit_expanded(commit.hash)
  end, 10000, "l expands the commit")

  cursor_on("directory")
  action.expand_or_select(session)
  t.wait_until(function()
    return not session.state:is_commit_dir_collapsed(commit.hash, directory.uuid)
  end, 5000, "l expands the directory")
  local selected = 0
  t:patch_table(action, "select", function()
    selected = selected + 1
  end)
  cursor_on("file")
  action.expand_or_select(session)
  t.assert_eq(1, selected, "l selects the file")
  cursor_on("commit")
  action.collapse_or_parent(session)
  t.wait_until(function()
    return not session.state:is_commit_expanded(commit.hash)
  end, 5000, "h collapses the commit")
  action.expand_or_select(session)
  t.wait_until(function()
    return session.state:is_commit_expanded(commit.hash)
  end, 10000, "l expands the commit again")
  cursor_on("directory")
end)

t:run()

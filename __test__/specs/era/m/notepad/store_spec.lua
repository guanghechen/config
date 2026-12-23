require("ark.bootstrap").setup()
local bootstrap = require("__test__.support.bootstrap")
local fs = require("__test__.support.fs")
local t = require("__test__.support.harness").new()

local S = era.m.notepad
local FLUSH_ON_EXIT = "guanghechen_notepad_flush_on_VimLeavePre"

---The bytes of `path`, or nil without the file.
---@param path                          string
---@return string|nil
local function read(path)
  return vim.uv.fs_stat(path) ~= nil and fs.read(path) or nil
end

---The store of a fresh notepad state whose workspace keeps its notes in `dirpath`, so quitting flushes it too.
---@param dirpath                       string
---@return era.m.notepad.Store
local function workspace_store(dirpath)
  local locate = dot.path.locate_workspace_filepath
  t:patch_table(dot.path, "locate_workspace_filepath", function(filename)
    return filename == "notepad" and dirpath or locate(filename)
  end)
  -- A fresh state module owns its own store, and its exit flush replaces the one of the previous module.
  t:patch_table(package.loaded, "era.m.notepad.state", nil)
  local store = S.state.store()
  t:defer(function()
    -- An unloaded store has nothing left to flush.
    store._flush_debounced:cancel()
    store._state = nil
  end)
  return store
end

---@param store                         era.m.notepad.Store
---@return string
local function notes(store)
  local state = store:load(false)
  local listed = {} ---@type string[]
  for _, uuid in ipairs(state.orders) do
    local item = state.items[uuid]
    store:__load_note_content__(item)
    listed[#listed + 1] = item.name .. "=" .. item.content
  end
  return table.concat(listed, " ")
end

t:test("editing a note leaves the file to the debounced flush", function()
  local dirpath = t:tempdir()
  local store = workspace_store(dirpath)
  local state = store:load(false)
  local uuid = state.active_uuid
  local filepath = vim.fs.joinpath(dirpath, "Note.md")

  store:update(uuid, { name = "Note", content = "a" })
  store:update(uuid, { name = "Note", content = "ab" })
  t.assert_eq("\n", read(filepath), "edits are not written one by one")

  t.assert_true(store:flush(), "flushed")
  t.assert_eq("ab\n", read(filepath))
end)

t:test("quitting right after a rename keeps the note under its new name", function()
  local dirpath = t:tempdir()
  local store = workspace_store(dirpath)
  local uuid = store:load(false).active_uuid
  store:update(uuid, { name = "Note", content = "hello" })
  store:rename(uuid, "Renamed")

  vim.api.nvim_exec_autocmds("VimLeavePre", { group = FLUSH_ON_EXIT })

  t.assert_eq("Renamed=hello", notes(S.Store.new(dirpath)))
end)

t:test("a rename whose file cannot move keeps the note under its old name", function()
  if stl.env.IS_WIN or vim.uv.getuid() == 0 then
    t.skip("chmod cannot deny directory writes to root or on Windows")
  end
  local reports = bootstrap.with_reporter(t)
  local dirpath = t:tempdir()
  local store = workspace_store(dirpath)
  local uuid = store:load(false).active_uuid
  store:update(uuid, { name = "Note", content = "hello" })
  t.assert_true(store:flush(), "flushed")
  -- A read-only folder refuses to move the note file.
  vim.uv.fs_chmod(dirpath, tonumber("555", 8))
  t:defer(function()
    vim.uv.fs_chmod(dirpath, tonumber("755", 8))
  end)

  t.assert_false(store:rename(uuid, "Renamed"), "rename refused")
  t.assert_false(store:update(uuid, { name = "Renamed", content = "hello" }), "renaming update refused")

  t.assert_eq("Note=hello", notes(store))
  t.assert_same({ "Failed to rename note file", "Failed to rename note file" }, bootstrap.messages(reports.error))
end)

t:test("a note whose file cannot be deleted stays listed", function()
  if stl.env.IS_WIN or vim.uv.getuid() == 0 then
    t.skip("chmod cannot deny directory writes to root or on Windows")
  end
  local reports = bootstrap.with_reporter(t)
  local dirpath = t:tempdir()
  local store = workspace_store(dirpath)
  store:load(false)
  local other = store:create("Other", "kept")
  t.assert_true(store:flush(), "flushed")
  local listed = notes(store)
  -- A read-only folder refuses to delete the note file.
  vim.uv.fs_chmod(dirpath, tonumber("555", 8))
  t:defer(function()
    vim.uv.fs_chmod(dirpath, tonumber("755", 8))
  end)

  t.assert_false(store:remove(other.uuid), "removal refused")
  t.assert_eq(listed, notes(store), "still listed")
  t.assert_eq("kept\n", read(vim.fs.joinpath(dirpath, "Other.md")), "the file stays")
  t.assert_same({ "Failed to delete note file" }, bootstrap.messages(reports.error))
end)

t:test("a lost or broken index is rebuilt from the note files without writing over them", function()
  bootstrap.with_reporter(t)
  for _, metadata in ipairs({ false, '{"items": [{"uuid": "a", "name": "Note"}' }) do
    local dirpath = t:tempdir()
    fs.write(vim.fs.joinpath(dirpath, "Note.md"), "precious\n")
    fs.write(vim.fs.joinpath(dirpath, "Other.md"), "other\n")
    if metadata then
      fs.write(vim.fs.joinpath(dirpath, ".__notepad__"), metadata)
    end
    local store = S.Store.new(dirpath)

    t.assert_eq("Note=precious Other=other", notes(store))
    t.assert_eq("precious\n", read(vim.fs.joinpath(dirpath, "Note.md")), "the default note keeps its file")
    t.assert_true(store:flush(), "flushed")
    t.assert_eq("Note=precious Other=other", notes(S.Store.new(dirpath)), "the rebuilt index persists")
  end
end)

t:test("quitting after only reading writes nothing, and a content edit leaves the index alone", function()
  local dirpath = t:tempdir()
  local store = workspace_store(dirpath)
  local uuid = store:load(false).active_uuid
  t.assert_true(store:flush(), "the new note is saved")
  local metadata = vim.fs.joinpath(dirpath, ".__notepad__")
  local note = vim.fs.joinpath(dirpath, "Note.md")
  ---@param path                        string
  ---@return string
  local function identity(path)
    local stat = assert(vim.uv.fs_stat(path))
    return string.format("%d:%d.%09d", stat.ino, stat.mtime.sec, stat.mtime.nsec)
  end
  local written = identity(metadata) .. " " .. identity(note)

  store:retrieve(uuid)
  vim.api.nvim_exec_autocmds("VimLeavePre", { group = FLUSH_ON_EXIT })
  t.assert_eq(written, identity(metadata) .. " " .. identity(note), "reading writes nothing")

  store:update(uuid, { name = "Note", content = "edited" })
  vim.api.nvim_exec_autocmds("VimLeavePre", { group = FLUSH_ON_EXIT })
  t.assert_eq(written:match("^%S+"), identity(metadata), "a content edit leaves the index alone")
  t.assert_eq("edited\n", read(note))
end)

t:test("the workspace keeps one store in its notepad directory, and a flush failing on quit is reported", function()
  local dirpath = t:tempdir()
  local store = workspace_store(dirpath)
  t.assert_true(S.state.store() == store, "every caller shares the store")
  store:load(false)
  t.assert_true(vim.uv.fs_stat(vim.fs.joinpath(dirpath, "Note.md")) ~= nil, "the first note is in the directory")

  t:patch_table(store, "flush", function()
    error("disk gone")
  end)
  local reports = bootstrap.with_reporter(t)
  vim.api.nvim_exec_autocmds("VimLeavePre", { group = FLUSH_ON_EXIT })
  t.assert_eq(1, #reports.error, "the failure is reported")
end)

---A store over a new directory whose notes are `contents`, by name, in order.
---@param contents                      {[1]: string, [2]: string}[]
---@return era.m.notepad.Store
---@return string dirpath
local function store_with(contents)
  local dirpath = t:tempdir()
  local store = S.Store.new(dirpath)
  local first = store:load(false).active_uuid
  for index, entry in ipairs(contents) do
    local item = index == 1 and store:retrieve(first) or store:create(entry[1])
    store:update(item.uuid, { name = entry[1], content = entry[2] })
  end
  t.assert_true(store:flush(), "flushed")
  return store, dirpath
end

t:test("names that share a file reuse its note instead of emptying it", function()
  local store, dirpath = store_with({ { "a/b", "x" }, { "Todo", "important" } })

  t.assert_eq("a/b", store:create("a_b").name, "a sanitized name finds the note of its file")
  -- Only a filesystem that ignores case stores `todo` in `Todo.md`.
  local insensitive = vim.uv.fs_stat(vim.fs.joinpath(dirpath, "todo.md")) ~= nil
  t.assert_eq(insensitive and "Todo" or "todo", store:create("todo").name)
  t.assert_true(store:flush(), "flushed")

  t.assert_eq("x\n", read(vim.fs.joinpath(dirpath, "a_b.md")))
  t.assert_eq("important\n", read(vim.fs.joinpath(dirpath, "Todo.md")))
end)

t:test("renaming onto the file of another note is rejected, while changing only the case keeps the note", function()
  bootstrap.with_reporter(t)
  local store, dirpath = store_with({ { "a/b", "x" }, { "Other", "other" } })
  local other = store:load(false).name_to_uuid["Other"]

  t.assert_eq(false, store:rename(other, "a_b"), "a_b is the file of a/b")
  t.assert_true(store:rename(other, "OTHER"), "the same note under another case")
  t.assert_true(store:flush(), "flushed")

  t.assert_eq("a/b=x OTHER=other", notes(S.Store.new(dirpath)))
end)

t:test("a note file missing from the index is adopted with its text", function()
  local store, dirpath = store_with({ { "Note", "first" } })
  fs.write(vim.fs.joinpath(dirpath, "Extra.md"), "kept\n")

  store:create("Extra")
  t.assert_true(store:flush(), "flushed")

  t.assert_eq("kept\n", read(vim.fs.joinpath(dirpath, "Extra.md")))
  t.assert_eq("Note=first Extra=kept", notes(S.Store.new(dirpath)))
end)

t:run()

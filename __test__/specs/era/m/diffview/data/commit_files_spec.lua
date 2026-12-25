require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()
local diffview = require("__test__.specs.era.m.diffview._support.diffview")
local fs = require("__test__.support.fs")
local git = require("__test__.support.git")
local data = require("era.m.diffview.data")

---@param root                          string
---@param rev                           string
---@return era.m.diffview.IFileEntry[]
local function files(root, rev)
  local hash = vim.trim(git.run(root, { "rev-parse", rev }))
  return t.await(stl.async.run_future(function()
    return data.fetch_commit_files(hash)
  end))
end

---@param entries                       era.m.diffview.IFileEntry[]
---@return string[]
local function summary(entries)
  local result = {} ---@type string[]
  for _, entry in ipairs(entries) do
    result[#result + 1] =
      string.format("%s %s +%d -%d", entry.status, entry.filepath, entry.insertions, entry.deletions)
  end
  table.sort(result)
  return result
end

t:test("commit files: the root commit lists the files it creates, like any later commit", function()
  local root = diffview.committed(t, { ["a.txt"] = { "one", "two" }, ["b.txt"] = { "bee" } })
  fs.write(root .. "/a.txt", { "one" })
  git.commit(root, "second")

  t.assert_same({ "A a.txt +2 -0", "A b.txt +1 -0" }, summary(files(root, "HEAD~1")), "root commit")
  t.assert_same({ "M a.txt +0 -1" }, summary(files(root, "HEAD")), "later commit")
end)

t:test("commit files: a renamed file is one entry with its previous path and its own counts", function()
  local root = diffview.committed(t, { ["a.txt"] = { "one", "two", "three", "four", "five" }, ["b.txt"] = { "bee" } })
  git.run(root, { "mv", "a.txt", "c.txt" })
  fs.write(root .. "/c.txt", { "one", "TWO", "three", "four", "five" })
  fs.write(root .. "/b.txt", { "BEE" })
  git.commit(root, "rename")

  local entries = files(root, "HEAD")
  t.assert_same({ "M b.txt +1 -1", "R c.txt +1 -1" }, summary(entries))
  for _, entry in ipairs(entries) do
    t.assert_eq(entry.status == "R" and "a.txt" or nil, entry.prev_filepath, entry.filepath)
  end
end)

-- Git quotes a path with a quote or a control character, and with core.quotePath, its default, a non-ASCII one.
t:test("commit files: paths that Git quotes come as they are", function()
  local root = diffview.committed(t, { ["a.txt"] = { "one" } })
  git.run(root, { "config", "core.quotePath", "true" })
  fs.write(root .. "/中文.txt", { "one" })
  fs.write(root .. '/q"uote.txt', { "one", "two" })
  git.commit(root, "quoted")

  t.assert_same({ 'A q"uote.txt +2 -0', "A 中文.txt +1 -0" }, summary(files(root, "HEAD")))
end)

t:test("path history: a path that Git quotes keeps its name and counts through a rename", function()
  local root = diffview.committed(t, { ['q"uote.txt'] = { "one", "two", "three", "four" } })
  git.run(root, { "config", "core.quotePath", "true" })
  git.run(root, { "mv", 'q"uote.txt', "重命名.txt" })
  fs.write(root .. "/重命名.txt", { "one", "TWO", "three", "four" })
  git.commit(root, "rename")

  local commits = t.await(stl.async.run_future(function()
    return data.fetch_log_page(1, 100, "重命名.txt")
  end))

  local rows = vim.tbl_map(function(commit)
    return string.format(
      "%s %s %s +%s -%s",
      commit.message,
      commit.file_status,
      commit.filepath,
      commit.file_insertions,
      commit.file_deletions
    )
  end, commits)
  t.assert_same({ "rename R 重命名.txt +1 -1", 'base A q"uote.txt +4 -0' }, rows)
end)

t:run()

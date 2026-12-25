local bootstrap = require("__test__.support.bootstrap")
local Future = require("stl.c.future")
local harness = require("__test__.support.harness")

local t = harness.new()

bootstrap.with_runtime(t, {
  stl = {
    c = { Future = Future },
    reporter = {
      error = function() end,
      warn = function() end,
    },
  },
  yoz = {
    canonical_path = {
      to_os_path = function(filepath)
        return filepath:gsub("/", "\\")
      end,
    },
  },
})
t:patch_table(vim, "schedule", function(callback)
  callback()
end)

local act = require("stl.git.act")

t:test("actions convert filesystem arguments and keep repository paths canonical", function()
  local commands = {} ---@type string[][]
  t:patch_table(vim, "system", function(command, _, callback)
    commands[#commands + 1] = command
    callback({ code = 0, stdout = "abc123\n", stderr = "" })
    return { kill = function() end }
  end)

  act.clone("https://example.test/repo.git", "C:/repos/example", nil)
  act.hash_object("C:/repo", "lua/era/m/git/status.lua", "content")
  act.update_index("C:/repo", "100644", "abc123", "lua/era/m/git/status.lua")
  act.hash_object("//server/share/repo", "lua/era/m/git/status.lua", "content")

  t.assert_eq(4, #commands, "Git commands")
  t.assert_eq([[C:\repos\example]], commands[1][#commands[1]], "clone destination")
  t.assert_eq([[C:\repo]], commands[2][3], "Git cwd")
  t.assert_eq([[\\server\share\repo]], commands[4][3], "UNC Git cwd")
  t.assert_eq("lua/era/m/git/status.lua", commands[2][8], "hash-object path")
  t.assert_eq("100644,abc123,lua/era/m/git/status.lua", commands[3][#commands[3]], "cacheinfo path")
end)

t:test("a clone and index writes killed by a signal fail, and the writes are reported", function()
  local reports = bootstrap.with_reporter(t)
  -- A process killed by a signal exits with code 0, here after it printed part of its output.
  t:patch_table(vim, "system", function(_, _, callback)
    callback({ code = 0, signal = 9, stdout = "partial", stderr = "" })
    return { kill = function() end }
  end)

  local clone = t.await(act.clone("https://example.test/repo.git", "/repos/example", nil))
  t.assert_false(clone.ok, "clone not done")
  t.assert_eq("", clone.stdout, "no partial output")
  t.assert_nil(t.await(act.hash_object("/repo", "f.txt", "content")), "no object name")
  t.assert_false(t.await(act.update_index("/repo", "100644", "abc123", "f.txt")), "index not updated")
  t.assert_same({ "Failed to hash object", "Failed to update index" }, bootstrap.messages(reports.warn))
end)

t:run()

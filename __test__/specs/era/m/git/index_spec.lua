local bootstrap = require("__test__.support.bootstrap")
local fs = require("__test__.support.fs")
local git = require("__test__.support.git")
local git_buffer = require("__test__.specs.era.m.git.buffer._support.git_buffer")
local harness = require("__test__.support.harness")

local t = harness.new()
git_buffer.with_futures(t)
bootstrap.with_runtime(t, {
  stl = { git = { exec = require("stl.git.exec") } },
  yoz = {
    canonical_path = {
      to_os_path = function(filepath)
        return filepath
      end,
    },
  },
})

local index = require("era.m.git.index")

t:test("same-worktree mutations run in FIFO order", function()
  local started = {} ---@type string[]
  local release = nil ---@type (fun(result: string): nil)|nil

  local first = index.run("/repo", function(resolve)
    started[#started + 1] = "first"
    release = resolve
  end)
  local second = index.run("/repo", function(resolve)
    started[#started + 1] = "second"
    resolve("second-result")
  end)

  t.assert_eq("first", table.concat(started, ","), "second task waits")
  assert(release)("first-result")
  t.assert_eq("first,second", table.concat(started, ","), "FIFO order")
  t.assert_eq("first-result", first:get_result(), "first result")
  t.assert_eq("second-result", second:get_result(), "second result")
end)

t:test("different worktrees can mutate independently", function()
  local started = {} ---@type string[]
  local release = nil ---@type (fun(result: boolean): nil)|nil

  index.run("/repo-a", function(resolve)
    started[#started + 1] = "a"
    release = resolve
  end)
  index.run("/repo-b", function(resolve)
    started[#started + 1] = "b"
    resolve(true)
  end)

  t.assert_eq("a,b", table.concat(started, ","), "independent queues")
  assert(release)(true)
end)

t:test("task exceptions reject and release the queue", function()
  local failed = index.run("/repo", function()
    error("injected failure")
  end)
  local recovered = index.run("/repo", function(resolve)
    resolve("recovered")
  end)

  t.assert_true(failed:is_failed(), "failed task rejected")
  t.assert_eq("recovered", recovered:get_result(), "next task started")
end)

t:test("a bracketed path stages only itself, not the files its pattern matches", function()
  local root = git.repo(t)
  fs.write(root .. "/a[1].txt", { "x" })
  fs.write(root .. "/a1.txt", { "y" })
  git.commit(root, "base")
  fs.write(root .. "/a[1].txt", { "x2" })
  fs.write(root .. "/a1.txt", { "y2" })

  t.assert_eq(0, t.await(index.transfer(root, "unstaged", { "a[1].txt" })).code, "staged")
  t.assert_eq("a[1].txt\n", git.run(root, { "diff", "--cached", "--name-only" }), "only the path itself is staged")
end)

t:test("a transfer hands Git each path once, in order, as NUL-delimited pathspecs on stdin", function()
  local calls = {} ---@type { args: string[], opts: stl.git.exec.IExecOpts }[]
  t:patch_table(stl.git.exec, "exec", function(args, opts)
    calls[#calls + 1] = { args = args, opts = opts }
    return stl.c.Future.resolve({ lines = {}, code = 0, signal = 0, stderr = "" })
  end)

  t.assert_eq(0, t.await(index.transfer("/repo", "unstaged", { "a", "a", "b" })).code, "staged")
  t.assert_eq(1, #calls, "Git commands")
  t.assert_same({ "add", "--pathspec-from-file=-", "--pathspec-file-nul" }, calls[1].args, "argv")
  t.assert_eq("a\0b\0", calls[1].opts.stdin, "pathspecs")
end)

t:test("a transfer that Git refuses resolves with Git's result and reports nothing itself", function()
  local reports = bootstrap.with_reporter(t)
  local root = git.repo(t)
  fs.write(root .. "/f.txt", { "x" })
  fs.write(root .. "/.git/index.lock", "")

  local result = t.await(index.transfer(root, "unstaged", { "f.txt" }))
  t.assert_eq(128, result.code, "exit code")
  t.assert_true(result.stderr:find("index.lock", 1, true) ~= nil, "Git's reason")
  t.assert_eq(0, #reports.warn + #reports.error, "reports")
end)

t:test("an unstage whose HEAD probe fails resolves with that failure and leaves the index alone", function()
  local root = git.repo(t)
  fs.write(root .. "/f.txt", { "x" })
  git.run(root, { "add", "f.txt" })
  ---@type stl.git.exec.IResult
  local probe = { lines = {}, code = 128, signal = 0, stderr = "fatal: bad object HEAD\n" }
  local exec, commands = stl.git.exec.exec, {} ---@type function, string[]
  t:patch_table(stl.git.exec, "exec", function(args, opts, token)
    commands[#commands + 1] = args[1]
    if args[1] == "rev-parse" then return stl.c.Future.resolve(probe) end
    return exec(args, opts, token)
  end)

  t.assert_same(probe, t.await(index.transfer(root, "staged", { "f.txt" })), "the probe's result")
  t.assert_same({ "rev-parse" }, commands, "Git commands")
  t.assert_eq("f.txt\n", git.run(root, { "ls-files" }), "the index entry")
end)

t:test("a transfer whose Git a signal killed fails rather than passing for a stage", function()
  t:patch_table(vim, "system", function(_, _, callback)
    -- vim.system reports exit code 0 for a process a signal killed.
    callback({ code = 0, signal = 9, stdout = "", stderr = "" })
    return {}
  end)

  local result = t.await(index.transfer("/repo", "unstaged", { "f.txt" }))
  t.assert_eq(137, result.code, "exit code")
  t.assert_eq(9, result.signal, "signal")
end)

t:test("a Lua error in a transfer resolves it as failed with the first line of the error", function()
  t:patch_table(stl.git.exec, "exec", function()
    error("injected failure", 0)
  end)

  local resolved, result = t.settle(index.transfer("/repo", "unstaged", { "f.txt" }))
  t.assert_true(resolved, "resolved rather than rejected")
  t.assert_same({ lines = {}, code = -1, signal = 0, stderr = "injected failure" }, result, "the failure, no traceback")
end)

t:test("a failed index write is reported with the action, the paths and Git's reason or exit", function()
  local reports = bootstrap.with_reporter(t)

  index.report_failure("stage", { "f.txt" }, { lines = {}, code = 128, signal = 0, stderr = "fatal: locked\n" })
  index.report_failure("unstage", { "a.txt", "b.txt", "c.txt" }, { lines = {}, code = 1, signal = 0, stderr = "" })
  index.report_failure("stage", { "f.txt" }, { lines = {}, code = 137, signal = 9, stderr = "" })

  t.assert_same({
    "Failed to stage `f.txt`: fatal: locked",
    "Failed to unstage `a.txt` and 2 more (exit 1)",
    "Failed to stage `f.txt` (signal 9)",
  }, bootstrap.messages(reports.warn))
  t.assert_same(
    { "stage", "unstage", "stage" },
    vim.tbl_map(function(report)
      return report.subject
    end, reports.warn),
    "subjects"
  )
end)

t:run()

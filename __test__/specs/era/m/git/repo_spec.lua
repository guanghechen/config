local bootstrap = require("__test__.support.bootstrap")
local Future = require("stl.c.future")
local harness = require("__test__.support.harness")

local t = harness.new()

---@class era.m.git.repo.test.IRequest
---@field resolve                      fun(result: table|nil): nil
---@field future                       stl.c.Future

local requests = {} ---@type era.m.git.repo.test.IRequest[]

bootstrap.with_global(t, "stl", {
  async = require("stl.async"),
  c = { Future = Future },
  git = {
    info = {
      get_repo_info = function()
        local future, resolve = Future.new_with_resolver()
        requests[#requests + 1] = { resolve = resolve, future = future }
        return future
      end,
    },
  },
})

local Repo = require("era.m.git.repo")

local function reset()
  requests = {}
end

local function resolve_repo(index)
  requests[index].resolve({
    abbrev_head = "main",
    detached = false,
    gitdir = "/repo/.git",
    toplevel = "/repo",
  })
end

t:test("concurrent creates of one toplevel share one future", function()
  reset()

  local first = Repo.create("/repo")
  local second = Repo.create("/repo")

  t.assert_eq(first, second, "shared future")
  t.assert_eq(1, #requests, "repo queries")

  resolve_repo(1)

  t.assert_true(first:is_done() and not first:is_failed(), "shared future resolved")
  t.assert_eq("main", first:get_result().abbrev_head, "abbrev head")
end)

-- However the first create settles, it leaves the in-flight slot, so the next create queries again.
for _, case in ipairs({
  {
    name = "successful create releases the in-flight entry",
    settle = function()
      resolve_repo(1)
    end,
  },
  {
    name = "failed create releases the in-flight entry",
    settle = function()
      requests[1].resolve(nil)
    end,
  },
  {
    name = "a failing repository read fails the create and releases the in-flight entry",
    settle = function(first)
      requests[1].future:__reject__("git failed") ---@diagnostic disable-line: invisible
      t.assert_true(first:is_failed(), "the create fails rather than staying pending")
    end,
  },
}) do
  t:test(case.name, function()
    reset()

    local first = Repo.create("/repo")
    case.settle(first)
    local second = Repo.create("/repo")

    t.assert_true(first ~= second, "new future after the first settles")
    t.assert_eq(2, #requests, "new repo query")
    requests[2].resolve(nil)
  end)
end

-- Git revision paths (`HEAD:<path>`) and pathspecs take `/` on every platform. Each toplevel has the form
-- `stl.git.info` reports on its platform: that platform's separator and no trailing separator.
t:test("get_relpath returns the slash path Git takes for Windows and POSIX paths", function()
  t:patch_global("yoz", require("yoz"))

  for _, case in ipairs({
    { toplevel = [[C:\repo]], file = [[C:\repo\lua\era\m\im\wsl.lua]] },
    { toplevel = "/repo", file = "/repo/lua/era/m/im/wsl.lua" },
  }) do
    local repo = setmetatable({ toplevel = case.toplevel }, Repo)
    t.assert_eq("lua/era/m/im/wsl.lua", repo:get_relpath(case.file), case.file)
  end
end)

t:run()

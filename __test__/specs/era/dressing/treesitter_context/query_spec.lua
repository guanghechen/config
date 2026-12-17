local bootstrap = require("__test__.support.bootstrap")
local t = require("__test__.support.harness").new()

-- The languages with a vendored context query.
---@type string[]
local LANGUAGES = {
  "bash",
  "c",
  "c_sharp",
  "cpp",
  "css",
  "dart",
  "diff",
  "fish",
  "glsl",
  "go",
  "html",
  "javascript",
  "json",
  "latex",
  "lua",
  "make",
  "markdown",
  "python",
  "rust",
  "sql",
  "toml",
  "tsx",
  "typescript",
  "vim",
  "xml",
  "yaml",
}

-- The module caches each language's query, so every case loads its own copy.
---@return era.dressing.treesitter_context.query
local function fresh_query()
  t:patch_table(package.loaded, "era.dressing.treesitter_context.query", nil)
  return require("era.dressing.treesitter_context.query")
end

---@param lines                         string[]
---@param lang                          string
---@return integer
local function highlighted(lines, lang)
  local bufnr = t:buffer(lines, { filetype = lang })
  vim.treesitter.start(bufnr, lang)
  t:defer(function()
    if vim.api.nvim_buf_is_valid(bufnr) then
      vim.treesitter.stop(bufnr)
    end
  end)
  return bufnr
end

---@param query                         era.dressing.treesitter_context.query
---@param bufnr                         integer
---@param row                           integer
---@param col                           integer
---@return integer[][]
local function ranges(query, bufnr, row, col)
  local result = {} ---@type integer[][]
  for _, candidate in ipairs(query.candidates(bufnr, row, col, function() end)) do
    result[#result + 1] = { candidate.first, candidate.last }
  end
  return result
end

t:test("each enclosing context node gives its header lines, outermost first", function()
  bootstrap.with_reporter(t)
  local query = fresh_query()
  local bufnr = highlighted({
    "local function outer(a)",
    "  for i = 1, 3 do",
    "    if a then",
    "      print(i)",
    "    end",
    "  end",
    "end",
  }, "lua")

  t.assert_same({ { 0, 0 }, { 1, 1 }, { 2, 2 } }, ranges(query, bufnr, 3, 6), "function, for and if")
end)

t:test("a signature spanning lines ends at its parameters", function()
  bootstrap.with_reporter(t)
  local query = fresh_query()
  local bufnr = highlighted({ "local function f(", "  a,", "  b", ")", "  return a", "end" }, "lua")

  t.assert_same({ { 0, 3 } }, ranges(query, bufnr, 4, 2), "through the closing parenthesis")
end)

t:test("a context keeps at most twenty lines", function()
  bootstrap.with_reporter(t)
  local query = fresh_query()
  local lines = { "local function f(" } ---@type string[]
  for index = 1, 25 do
    lines[#lines + 1] = ("  a%d,"):format(index)
  end
  vim.list_extend(lines, { ")", "  return a1", "end" })
  local bufnr = highlighted(lines, "lua")

  t.assert_same({ { 0, 19 } }, ranges(query, bufnr, 27, 2), "first twenty lines")
end)

t:test("contexts of an injected tree follow those of its host in document order", function()
  bootstrap.with_reporter(t)
  local query = fresh_query()
  local bufnr = highlighted({
    "# Title",
    "",
    "```lua",
    "local function f()",
    "  print(1)",
    "end",
    "```",
  }, "markdown")
  -- Injections parse along with the host; parsing them is covered below.
  vim.treesitter.get_parser(bufnr):parse(true)

  t.assert_same({ { 0, 0 }, { 3, 3 } }, ranges(query, bufnr, 4, 2), "section, then the Lua function")
end)

t:test("a parse that cannot finish at once reports when it completes", function()
  bootstrap.with_reporter(t)
  local query = fresh_query()
  -- Far more than the 3 ms a parse runs before it yields.
  local lines = { "local function f()" } ---@type string[]
  for index = 1, 30000 do
    lines[#lines + 1] = ("  local v%d = %d"):format(index, index)
  end
  lines[#lines + 1] = "end"
  local bufnr = highlighted(lines, "lua")

  local parsed = 0 ---@type integer
  query.candidates(bufnr, 15000, 2, function()
    parsed = parsed + 1
  end)
  t.wait_until(function()
    return parsed > 0
  end, 10000, "the parse completes")
  local again = 0 ---@type integer
  local candidates = query.candidates(bufnr, 15000, 2, function()
    again = again + 1
  end)
  t.assert_same({ 0, 0 }, { candidates[1].first, candidates[1].last }, "the context from the parsed tree")
  t.assert_eq(1, #candidates, "one context")
  t.drain()
  t.assert_eq(0, again, "a parse finished at once does not report")
  t.assert_eq(1, parsed, "the first parse reports once")
end)

t:test("a context query that fails to load is reported once and gives no contexts", function()
  local reports = bootstrap.with_reporter(t)
  local query = fresh_query()
  vim.treesitter.query.set("lua", "context", "(no_such_node) @context")
  t:defer(function()
    vim.treesitter.query.set("lua", "context", nil)
  end)
  local bufnr = highlighted({ "local function f()", "  return 1", "end" }, "lua")

  t.assert_same({}, ranges(query, bufnr, 1, 2), "first lookup")
  t.assert_same({}, ranges(query, bufnr, 1, 2), "second lookup")
  t.assert_eq(1, #reports.error, "reports")
end)

for _, lang in ipairs(LANGUAGES) do
  t:test(lang .. " context query loads with the installed parser", function()
    -- The parsers nvim-treesitter installs, which the configuration puts on the runtimepath.
    local runtimepath = vim.o.runtimepath ---@type string
    vim.opt.runtimepath:append(vim.fn.stdpath("data") .. "/treesitter")
    t:defer(function()
      vim.o.runtimepath = runtimepath
    end)
    if not vim.treesitter.language.add(lang) then
      t.skip("no " .. lang .. " parser installed")
    end
    local ok, result = pcall(vim.treesitter.query.get, lang, "context")
    t.assert_true(ok, tostring(result))
    t.assert_true(result ~= nil, "query found")
  end)
end

t:run()

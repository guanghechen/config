local bootstrap = require("__test__.support.bootstrap")
local harness = require("__test__.support.harness")
local t = harness.new()

local scheduled_lints = {} ---@type integer[]

t:patch_global("yoz", require("yoz"))
bootstrap.with_global(t, "stl", {
  -- Dictionaries are written to existing temporary directories.
  env = { mkdirs = function() end },
  fs = require("stl.fs"),
  nvim = { fn = require("stl.nvim.fn") },
  string = require("stl.string"),
  reporter = {},
})
bootstrap.with_global(t, "dot", {
  path = { join = vim.fs.joinpath },
  state = {
    status = {
      lint_schedule_nr = {
        next = function(_, bufnr)
          scheduled_lints[#scheduled_lints + 1] = bufnr
        end,
      },
    },
  },
})
local Lint = require("era.m.lint")
bootstrap.with_global(t, "era", { m = { lint = Lint } })
local Cspell = require("era.m.lsp.cspell")

local NAMESPACE = vim.api.nvim_create_namespace("__test__.era.m.lsp.cspell") ---@type integer

Cspell.dressing()
t:defer(function()
  for _, client in ipairs(vim.lsp.get_clients({ name = Cspell.CLIENT_NAME })) do
    client:stop(true)
  end
end)

---A buffer holding `line`, a file in a temporary directory unless `options` say otherwise, whose lint reports `word`
---as unknown with `suggestions`, and the cspell client the report attaches to it.
---@param line                          string
---@param word                          string
---@param suggestions                   string[]
---@param options                       ?__test__.support.harness.IBufferOptions
---@return integer
---@return vim.lsp.Client
local function cspell_buffer(line, word, suggestions, options)
  local bufnr = t:buffer({ line }, options or { name = t:tempdir() .. "/note.md", scratch = false })
  local col = assert(line:find(word, 1, true)) - 1 ---@type integer
  vim.diagnostic.set(NAMESPACE, bufnr, {
    {
      lnum = 0,
      col = col,
      end_col = col + #word,
      severity = vim.diagnostic.severity.INFO,
      source = "cspell",
      message = string.format("Unknown word (%s) Suggestions: [%s]", word, table.concat(suggestions, ", ")),
    },
  })
  local client = vim.lsp.get_clients({ bufnr = bufnr, name = Cspell.CLIENT_NAME })[1]
  t.assert_true(client ~= nil and client.initialized, "cspell client attached")
  return bufnr, assert(client)
end

---@param bufnr                         integer
---@param character                     integer
---@param only                          ?string[]
---@return lsp.CodeActionParams
local function action_params(bufnr, character, only)
  local position = { line = 0, character = character } ---@type lsp.Position
  return {
    textDocument = { uri = vim.uri.from_buf(bufnr) },
    range = { start = position, ["end"] = position },
    context = { diagnostics = {}, only = only },
  }
end

---@param client                        vim.lsp.Client
---@param bufnr                         integer
---@param params                        lsp.CodeActionParams
---@return lsp.CodeAction[]
local function code_actions(client, bufnr, params)
  local response = assert(client:request_sync("textDocument/codeAction", params, 5000, bufnr))
  t.assert_nil(response.err, "response error")
  return response.result
end

---@param actions                       lsp.CodeAction[]
---@return string[]
local function titles(actions)
  return vim.tbl_map(function(action)
    return action.title
  end, actions)
end

t:test("cspell diagnostics attach one client that answers code actions without document sync", function()
  local _, client = cspell_buffer("Ths is fine", "Ths", { "This" })
  t.assert_same({ codeActionKinds = { "quickfix" } }, client.server_capabilities.codeActionProvider, "code actions")
  t.assert_same({ openClose = false, change = 0 }, client.server_capabilities.textDocumentSync, "document sync")

  local _, other = cspell_buffer("Teh end", "Teh", { "The" })
  t.assert_eq(client.id, other.id, "one client for every buffer")
end)

t:test("a lint that finishes after its buffer was unloaded starts no client", function()
  for _, client in ipairs(vim.lsp.get_clients({ name = Cspell.CLIENT_NAME })) do
    client:stop(true)
  end
  t.wait_until(function()
    return #vim.lsp.get_clients({ name = Cspell.CLIENT_NAME }) == 0
  end, 5000, "no cspell client")
  local bufnr = t:buffer({ "Ths is fine" }, { name = t:tempdir() .. "/note.md", scratch = false })
  vim.cmd("bunload! " .. bufnr)

  vim.diagnostic.set(NAMESPACE, bufnr, {
    { lnum = 0, col = 0, end_col = 3, message = "Unknown word (Ths)", source = "cspell" },
  })

  t.assert_same({}, vim.lsp.get_clients({ name = Cspell.CLIENT_NAME }), "clients")
end)

t:test("diagnostics from other sources attach no client", function()
  local bufnr = t:buffer({ "echo $x" }, { name = t:tempdir() .. "/run.sh", scratch = false })
  vim.diagnostic.set(NAMESPACE, bufnr, {
    { lnum = 0, col = 5, message = "Double quote to prevent globbing.", source = "shellcheck" },
  })
  t.assert_same({}, vim.lsp.get_clients({ bufnr = bufnr, name = Cspell.CLIENT_NAME }), "clients")
end)

t:test("code actions offer up to five distinct replacements and then the dictionary", function()
  local suggestions = { "this", "thus", "this", "ths", "th", "tho", "thy", "the" }
  local bufnr, client = cspell_buffer("Ths is fine", "Ths", suggestions)

  local actions = code_actions(client, bufnr, action_params(bufnr, 1))

  t.assert_same({
    'replace "Ths" with "This"',
    'replace "Ths" with "Thus"',
    'replace "Ths" with "Th"',
    'replace "Ths" with "Tho"',
    'replace "Ths" with "Thy"',
    'add "ths" to dictionary',
  }, titles(actions), "titles")
  t.assert_true(vim.tbl_isempty(client.requests), "nothing pending")
end)

t:test("positions arrive in UTF-16 and find the word after wider characters", function()
  local bufnr, client = cspell_buffer("éééé Ths", "Ths", { "This" })
  -- Each "é" takes one UTF-16 unit and two bytes: character 6 is the "h" at byte 10, while byte 6 is inside an "é".
  local actions = code_actions(client, bufnr, action_params(bufnr, 6))
  t.assert_same({ 'replace "Ths" with "This"', 'add "ths" to dictionary' }, titles(actions), "titles")
end)

t:test("in the current buffer the fixes are for the word under the cursor, wherever the selection starts", function()
  local options = { name = t:tempdir() .. "/note.md", scratch = false, current = true }
  local bufnr, client = cspell_buffer("Fine and Ths here", "Ths", { "This" }, options)
  vim.api.nvim_win_set_cursor(0, { 1, 10 })
  -- A linewise selection starts the requested range at the start of the line.
  local params = action_params(bufnr, 0)
  params.range["end"] = { line = 0, character = 17 }

  local actions = code_actions(client, bufnr, params)

  t.assert_same({ 'replace "Ths" with "This"', 'add "ths" to dictionary' }, titles(actions), "titles")
end)

t:test("an unnamed buffer gets its fixes without creating another buffer", function()
  local bufnr, client = cspell_buffer("Ths is fine", "Ths", { "This" }, { scratch = false, current = true })
  local buffers = #vim.api.nvim_list_bufs() ---@type integer
  vim.api.nvim_win_set_cursor(0, { 1, 1 })

  local actions = code_actions(client, bufnr, action_params(bufnr, 1))

  t.assert_same({ 'replace "Ths" with "This"', 'add "ths" to dictionary' }, titles(actions), "titles")
  t.assert_eq(buffers, #vim.api.nvim_list_bufs(), "buffers")
end)

t:test("a request for other kinds of code actions than quick fixes gets none", function()
  local bufnr, client = cspell_buffer("Ths is fine", "Ths", { "This" })
  t.assert_same({}, code_actions(client, bufnr, action_params(bufnr, 1, { "source.organizeImports" })), "source")
  -- Core keeps only actions of the requested kind or a kind below it; these are plain quick fixes.
  t.assert_same({}, code_actions(client, bufnr, action_params(bufnr, 1, { "quickfix.spelling" })), "sub-kind")
  t.assert_eq(2, #code_actions(client, bufnr, action_params(bufnr, 1, { "quickfix" })), "quick fixes")
end)

t:test("the replace command rewrites the word and lints the buffer again", function()
  local bufnr, client = cspell_buffer("Ths is fine", "Ths", { "This" })
  local reports = bootstrap.with_reporter(t)
  local actions = code_actions(client, bufnr, action_params(bufnr, 1))

  client:exec_cmd(assert(actions[1].command), { bufnr = bufnr })
  t.drain()

  t.assert_same({ "This is fine" }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, true), "replaced line")
  t.assert_same({ 'Replaced "Ths" with "This".' }, bootstrap.messages(reports.info), "reports")
  t.assert_true(vim.list_contains(scheduled_lints, bufnr), "linted again")
end)

t:test("the dictionary command adds the word it offered to the nearest cspell dictionary", function()
  local directory = t:tempdir()
  local dictionary = directory .. "/.cspell.json" ---@type string
  vim.fn.writefile({ vim.json.encode({ version = "0.2", words = { "placeholder" } }) }, dictionary)
  local options = { name = directory .. "/note.md", scratch = false, current = true }
  local bufnr, client = cspell_buffer("Ths is fine", "Ths", { "This" }, options)
  bootstrap.with_reporter(t)
  vim.api.nvim_win_set_cursor(0, { 1, 1 })
  local actions = code_actions(client, bufnr, action_params(bufnr, 1))

  -- The command runs once the cursor has moved on, as after choosing from a picker.
  vim.api.nvim_win_set_cursor(0, { 1, 8 })
  client:exec_cmd(assert(actions[#actions].command), { bufnr = bufnr })

  local words = vim.json.decode(table.concat(vim.fn.readfile(dictionary), "\n")).words
  t.assert_same({ "placeholder", "ths" }, words, "dictionary words")
end)

t:test("a failure answers the request with an error and reports it", function()
  local bufnr, client = cspell_buffer("Ths is fine", "Ths", { "This" })
  local reports = bootstrap.with_reporter(t)
  t:patch_table(Lint, "word_context", function()
    error("broken word lookup")
  end)

  local response = assert(client:request_sync("textDocument/codeAction", action_params(bufnr, 1), 5000, bufnr))

  t.assert_eq(vim.lsp.protocol.ErrorCodes.InternalError, response.err and response.err.code, "error code")
  t.assert_same({ "Failed to offer the cspell fixes." }, bootstrap.messages(reports.error), "reports")
  t.assert_true(vim.tbl_isempty(client.requests), "nothing pending")
end)

t:test("stopping the client ends the in-process server", function()
  for _, force in ipairs({ false, true }) do
    local _, client = cspell_buffer("Ths is fine", "Ths", { "This" })
    client:stop(force)
    t.wait_until(function()
      return client:is_stopped() and vim.lsp.get_client_by_id(client.id) == nil
    end, 5000, "client stopped, force " .. tostring(force))
  end
end)

t:run()

local t = require("__test__.support.harness").new()

---Opens a UI child whose tab source is a Lua file with the single symbol `sample`, named at {1, 15}, and loads the
---symbol picker there as the `find_symbols` global; the child also keeps `composer`, `controls`, `current_source` and
---the reported `errors` as globals.
---@return __test__.support.UI
local function open()
  local filepath = vim.fs.joinpath(t:tempdir(), "sample.lua")
  vim.fn.writefile({ "local function sample()", "  return true", "end" }, filepath)
  local ui = require("__test__.support.ui").open(t, { width = 160, height = 50, runtime = "ark" })
  ui:lua(
    [[
    local filepath = ...
    errors = {}
    stl.reporter.error = function(report) errors[#errors + 1] = report end
    current_source = assert(dot.buf.loadfile(filepath))
    dot.tab.retrieve_bufnr_sourcefile = function() return current_source end
    controls = {}
    for key, value in pairs({
      search_pattern = "", flag_fuzzy = false, flag_regex = false,
      flag_case_sensitive = false, flag_viewtype = "tree", flag_foldempty = true,
    }) do
      controls[key] = stl.c.Observable.from_value(value)
    end
    dot.context.select.lsp_symbols = controls
    local client = {
      offset_encoding = "utf-8",
      server_capabilities = {documentSymbolProvider = true},
      supports_method = function(_, method) return method == "textDocument/documentSymbol" end,
      request = function(_, _, _, callback)
        callback(nil, {{
          name = "sample", kind = vim.lsp.protocol.SymbolKind.Function,
          range = {start = {line = 0, character = 0}, ["end"] = {line = 2, character = 3}},
          selectionRange = {start = {line = 0, character = 15}, ["end"] = {line = 0, character = 21}},
        }})
        return true, 1
      end,
    }
    vim.lsp.get_clients = function() return {client} end
    local new = era.m.picker.TreeComposer.new
    era.m.picker.TreeComposer.new = function(props)
      composer = new(props)
      return composer
    end
    find_symbols = assert(loadfile(vim.api.nvim_get_runtime_file("lua/era/fn/find-lsp-symbols.lua", false)[1]))()
  ]],
    filepath
  )
  return ui
end

t:test("symbol preview clears its range when the filter or source removes the target", function()
  local ui = open()
  ui:lua([[
    find_symbols()
    preview = composer.preview
  ]])

  ---@param title                       ?string
  ---@param has_range                   boolean
  ---@return table
  local function wait_preview(title, has_range)
    local snapshot
    ui:wait_until(function()
      snapshot = ui:lua([[
        local result = preview._last_result
        local bufnr, winnr = preview:get_bufnr(), preview:get_winnr()
        local marks = bufnr and vim.api.nvim_buf_get_extmarks(bufnr, dot.var.nsnr.picker_preview_visual, 0, -1, {}) or {}
        return {
          title = result and result.title, has_range = result and result.has_range == true or false,
          marks = #marks, winhighlight = winnr and vim.api.nvim_get_option_value("winhighlight", {win = winnr}),
          errors = errors,
        }
      ]])
      return snapshot.title ~= nil and (title == nil or snapshot.title == title) and snapshot.has_range == has_range
    end, 5000)
    t.assert_eq(0, #snapshot.errors, vim.inspect(snapshot.errors))
    return snapshot
  end

  local ranged = wait_preview(nil, true)
  t.assert_true(ranged.marks > 0)
  t.assert_true(ranged.winhighlight:find("CursorLine:m_pk_preview_range_current", 1, true) ~= nil)

  ui:lua([[controls.search_pattern:next("no_matching_symbol")]])
  local empty = wait_preview("No Symbol Selected", false)
  t.assert_eq(0, empty.marks, "empty results clear the previous range")
  t.assert_true(empty.winhighlight:find("CursorLine:m_pk_preview_current", 1, true) ~= nil)

  ui:lua([[controls.search_pattern:next("")]])
  t.assert_true(wait_preview(nil, true).marks > 0)
  ui:lua([[current_source = nil; find_symbols()]])
  local missing = wait_preview("No Source File", false)
  t.assert_eq(0, missing.marks, "missing sources clear the previous range")
  t.assert_true(missing.winhighlight:find("CursorLine:m_pk_preview_current", 1, true) ~= nil)
end)

t:test("confirming a symbol puts the cursor on its name from Insert or Normal mode", function()
  local ui = open()

  ---Opens the picker from Normal mode with the source cursor at `cursor`, types `keys` once the symbol is previewed
  ---and returns the source cursor after the picker closed.
  ---@param cursor                      integer[]
  ---@param keys                        string
  ---@return integer[]
  local function confirm(cursor, keys)
    ui:lua(
      [[
      vim.api.nvim_win_set_buf(0, current_source)
      vim.api.nvim_win_set_cursor(0, ...)
      find_symbols()
    ]],
      cursor
    )
    ui:wait_lua(
      [[
      local result = composer:isfocused() and composer.preview._last_result
      return result and result.has_range
    ]],
      5000,
      "symbol previewed"
    )
    ui:rpc("nvim_input", keys)
    return ui:wait_lua(
      [[
      return vim.api.nvim_get_mode().mode == "n" and not composer:isvisible() and vim.api.nvim_win_get_cursor(0)
    ]],
      5000,
      "picker closed in Normal mode"
    )
  end

  -- From the second character of the name, a cursor left in place would stay one character right of the symbol.
  t.assert_same({ 1, 15 }, confirm({ 1, 16 }, "a<CR>"), "Insert mode in the finder")
  t.assert_same({ 1, 15 }, confirm({ 3, 0 }, "<CR>"), "Normal mode in the finder")
  local errors = ui:lua([[return errors]])
  t.assert_eq(0, #errors, vim.inspect(errors))
end)

t:test("requesting symbols leaves the documentSymbol client count to LSP attach and detach", function()
  local ui = open()
  -- Two attached clients support documentSymbol: detaching one must leave the window breadcrumbs requesting.
  ui:lua([[
    vim.b[current_source].support_documentSymbol = 2
    find_symbols()
  ]])
  ui:wait_lua(
    [[
    local result = composer.preview._last_result
    return result and result.has_range
  ]],
    5000,
    "symbols received"
  )
  t.assert_eq(2, ui:lua([[return vim.b[current_source].support_documentSymbol]]))
end)

t:run()

local __module_name__ = "era.m.lsp.cspell" ---@type string

local CLIENT_NAME = "cspell" ---@type string
-- nvim-lint marks the diagnostics of its cspell linter with this source.
local SOURCE = "cspell" ---@type string
local KIND = "quickfix" ---@type string
local REPLACE_COMMAND = "era.cspell.replace" ---@type string
local ADD_WORD_COMMAND = "era.cspell.add_word" ---@type string
local SUGGESTION_LIMIT = 5 ---@type integer

-- The server only answers code actions; without document sync, attaching it sends no didOpen, didChange or didSave.
-- Positions use UTF-16 like lua_ls, vtsls and most other servers here; a buffer it shares with a UTF-8 server, such as
-- rust-analyzer or ruff, gets a harmless mixed-encodings warning in :checkhealth vim.lsp.
---@type lsp.ServerCapabilities
local CAPABILITIES = {
  codeActionProvider = { codeActionKinds = { KIND } },
  textDocumentSync = { openClose = false, change = 0 },
}

---@param only                          ?string[]
---@return boolean
local function offers_quickfix(only)
  return only == nil or vim.list_contains(only, KIND)
end

---The loaded buffer that `uri` names, without creating one. Unnamed buffers all share the `file://` URI, so the current
---buffer, which code actions come from, goes first.
---@param uri                           string
---@return integer|nil
local function find_buffer(uri)
  local current = vim.api.nvim_get_current_buf() ---@type integer
  if vim.uri.from_buf(current) == uri then return current end
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and vim.uri.from_buf(bufnr) == uri then return bufnr end
  end
  return nil
end

---The fixes for the cspell diagnostic on one word: up to five replacements, then adding the word to the dictionary.
---In the current buffer the word is the one under the cursor, since a linewise or wider selection does not start at it;
---elsewhere it is the one at the start of the requested range.
---@param params                        lsp.CodeActionParams
---@return lsp.CodeAction[]
local function code_actions(params)
  if not offers_quickfix(params.context and params.context.only) then return {} end

  local bufnr = find_buffer(params.textDocument.uri)
  if bufnr == nil then return {} end
  local lnum, col ---@type integer, integer
  if bufnr == vim.api.nvim_get_current_buf() then
    local cursor = vim.api.nvim_win_get_cursor(0)
    lnum, col = cursor[1] - 1, cursor[2]
  else
    lnum = params.range.start.line
    local line = vim.api.nvim_buf_get_lines(bufnr, lnum, lnum + 1, false)[1] or "" ---@type string
    col = vim.str_byteindex(line, "utf-16", params.range.start.character, false)
  end
  local word = era.m.lint.word_context(bufnr, lnum, col)
  local diagnostic = era.m.lint.find_cspell_diagnostic(bufnr, lnum, word)
  if word == nil or diagnostic == nil then return {} end

  local actions = {} ---@type lsp.CodeAction[]
  local seen = {} ---@type table<string, true>
  for _, suggestion in ipairs(era.m.lint.cspell_suggestions_from_diagnostic(diagnostic)) do
    local preview = era.m.lint.preview_cspell_suggestion(word, suggestion) ---@type string
    if preview ~= "" and preview ~= word.text and not seen[preview] then
      seen[preview] = true
      actions[#actions + 1] = {
        title = string.format('replace "%s" with "%s"', word.text, preview),
        kind = KIND,
        command = { title = preview, command = REPLACE_COMMAND, arguments = { bufnr, lnum, col, suggestion } },
      }
      if #actions >= SUGGESTION_LIMIT then break end
    end
  end
  actions[#actions + 1] = {
    title = string.format('add "%s" to dictionary', word.normalized),
    kind = KIND,
    command = { title = word.normalized, command = ADD_WORD_COMMAND, arguments = { word.normalized } },
  }
  return actions
end

---@param dispatchers                   vim.lsp.rpc.Dispatchers
---@return vim.lsp.rpc.Client
local function serve(dispatchers)
  local closing = false ---@type boolean
  local message_id = 0 ---@type integer

  ---@return nil
  local function close()
    if closing then return end
    closing = true
    dispatchers.on_exit(0, 0)
  end

  return {
    request = function(method, params, callback, notify_reply_callback)
      message_id = message_id + 1
      if method == "initialize" then
        callback(nil, { capabilities = CAPABILITIES, serverInfo = { name = CLIENT_NAME } }, message_id)
      elseif method == "textDocument/codeAction" then
        -- A failure answers this request alone, so the code actions of the other servers still show.
        local ok, result = pcall(code_actions, params)
        if ok then
          callback(nil, result, message_id)
        else
          stl.reporter.error({
            from = __module_name__,
            subject = "codeAction",
            message = "Failed to offer the cspell fixes.",
            details = { error = result },
          })
          local err = { code = vim.lsp.protocol.ErrorCodes.InternalError, message = tostring(result) }
          callback(err, nil, message_id)
        end
      else
        callback(nil, nil, message_id)
      end
      -- Answered synchronously, so the client must not keep the request pending.
      if notify_reply_callback ~= nil then notify_reply_callback(message_id) end
      return true, message_id
    end,
    notify = function(method)
      if method == "exit" then close() end
      return true
    end,
    is_closing = function()
      return closing
    end,
    terminate = close,
  }
end

---@type vim.lsp.ClientConfig
local CONFIG = {
  name = CLIENT_NAME,
  cmd = serve,
  commands = {
    [REPLACE_COMMAND] = function(command)
      local arguments = command.arguments --[[@as [integer, integer, integer, string] ]]
      era.m.lint.apply_cspell_suggestion(arguments[1], arguments[2], arguments[3], arguments[4])
    end,
    [ADD_WORD_COMMAND] = function(command)
      local arguments = command.arguments --[[@as [string] ]]
      era.m.lint.spellcheck_register(arguments[1])
    end,
  },
}

---@class era.m.lsp.cspell
---@field public CLIENT_NAME            string The client that serves the fixes; no language server to show.
local M = { CLIENT_NAME = CLIENT_NAME }

---Attaches an in-process language server to each buffer whose lint reports cspell diagnostics, so the code actions of
---the buffer offer their fixes.
---@return nil
function M.dressing()
  vim.api.nvim_create_autocmd("DiagnosticChanged", {
    group = stl.nvim.fn.augroup(__module_name__),
    callback = function(args)
      -- One change carries the diagnostics of one namespace, so the first tells whose they are.
      local diagnostic = args.data and args.data.diagnostics and args.data.diagnostics[1] ---@type vim.Diagnostic|nil
      if diagnostic == nil or diagnostic.source ~= SOURCE then return end
      local bufnr = args.buf ---@type integer
      -- A lint that finishes after its buffer was unloaded still publishes to it.
      if not vim.api.nvim_buf_is_loaded(bufnr) then return end
      if #vim.lsp.get_clients({ bufnr = bufnr, name = CLIENT_NAME }) > 0 then return end
      vim.lsp.start(CONFIG, { bufnr = bufnr })
    end,
  })
end

return M

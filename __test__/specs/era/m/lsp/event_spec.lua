local bootstrap = require("__test__.support.bootstrap")
local harness = require("__test__.support.harness")

local t = harness.new()

-- Display switches observed by Event.dressing(); a case flips a switch and runs its observer.
local switches = { code_lens = true, inlay_hints = true } ---@type table<string, boolean>
local switch_observers = {} ---@type table<table, fun(): nil>

bootstrap.with_global(t, "stl", {
  fn = {
    observe = function(observables, callback)
      for _, observable in ipairs(observables) do
        switch_observers[observable] = callback
      end
      return { unsubscribe = function() end }
    end,
  },
  nvim = {
    fn = {
      augroup = function(name)
        return vim.api.nvim_create_augroup(name, { clear = true })
      end,
      bindkeys = require("stl.nvim.fn").bindkeys,
    },
  },
})
bootstrap.with_global(t, "dot", {
  context = {
    lsp = {
      code_lens = {
        snapshot = function()
          return switches.code_lens
        end,
      },
      inlay_hints = {
        snapshot = function()
          return switches.inlay_hints
        end,
      },
    },
  },
})

---@param name                          "code_lens"|"inlay_hints"
---@param enabled                       boolean
---@return nil
local function set_switch(name, enabled)
  switches[name] = enabled
  assert(switch_observers[dot.context.lsp[name]], name .. " observer")()
end

local completion_loads = 0 ---@type integer
t:patch_table(package.preload, "era.keystroke.cmp", function()
  completion_loads = completion_loads + 1
  return {
    get_lsp_capabilities = function()
      return {}
    end,
  }
end)
t:patch_table(package.loaded, "era.keystroke.cmp", nil)

local Event = require("era.m.lsp.event")
local Methods = vim.lsp.protocol.Methods

---@type table<integer, vim.lsp.Client>
local clients = {}
local next_client_id = 100 ---@type integer

t:patch_table(vim.lsp, "get_clients", function(opts)
  opts = opts or {}
  local result = {} ---@type vim.lsp.Client[]
  for _, client in pairs(clients) do
    if
      (opts.id == nil or client.id == opts.id)
      and (opts.name == nil or client.name == opts.name)
      and (opts.bufnr == nil or client.attached_buffers[opts.bufnr] ~= nil)
      and (opts.method == nil or client:supports_method(opts.method, opts.bufnr))
    then
      result[#result + 1] = client
    end
  end
  table.sort(result, function(a, b)
    return a.id < b.id
  end)
  return result
end)
t:patch_table(vim.lsp, "get_client_by_id", function(client_id)
  return clients[client_id]
end)

local function update_registrations(registrations, ctx, supported)
  local client = clients[ctx.client_id]
  for _, registration in ipairs(registrations) do
    ---@diagnostic disable-next-line: undefined-field
    client.methods[registration.method] = supported
  end
  return vim.NIL
end

t:patch_table(vim.lsp.handlers, Methods.client_registerCapability, function(_, params, ctx)
  return update_registrations(params.registrations or {}, ctx, true)
end)
t:patch_table(vim.lsp.handlers, Methods.client_unregisterCapability, function(_, params, ctx)
  return update_registrations(params.unregisterations or {}, ctx, false)
end)

Event.dressing()

---@param bufnr                         integer
---@param name                          string
---@param methods                       ?table<string, boolean>
---@return vim.lsp.Client
local function add_client(bufnr, name, methods)
  next_client_id = next_client_id + 1
  local client = {
    id = next_client_id,
    name = name,
    methods = methods or {},
    attached_buffers = { [bufnr] = true },
    server_capabilities = {},
  } ---@type any
  function client:supports_method(method)
    return self.methods[method] == true
  end
  clients[client.id] = client
  return client
end

---The methods behind the generic K, gD and gK mappings, which bind only where an attached client serves them. A new
---table each time, since registrations update a fake client's methods in place.
---@return table<string, boolean>
local function generic_methods()
  return {
    [Methods.textDocument_declaration] = true,
    [Methods.textDocument_hover] = true,
    [Methods.textDocument_signatureHelp] = true,
  }
end

-- A scratch buffer, or a listed file buffer when `listed` is true, that the fake clients leave before it is deleted
-- when the case ends.
---@param listed                        ?boolean
---@return integer
local function new_buffer(listed)
  local bufnr = t:buffer(nil, { listed = listed })
  t:defer(function()
    for client_id, client in pairs(clients) do
      client.attached_buffers[bufnr] = nil
      if vim.tbl_isempty(client.attached_buffers) then clients[client_id] = nil end
    end
  end)
  return bufnr
end

---@param bufnr                         integer
---@param mode                          string
---@param lhs                           string
---@return string|nil
local function map_desc(bufnr, mode, lhs)
  for _, keymap in ipairs(vim.api.nvim_buf_get_keymap(bufnr, mode)) do
    if keymap.lhs == lhs then return keymap.desc end
  end
end

---@param bufnr                         integer
---@param desc                          string
---@return integer
local function count_desc(bufnr, desc)
  local count = 0 ---@type integer
  for _, mode in ipairs({ "n", "x", "i", "s" }) do
    for _, keymap in ipairs(vim.api.nvim_buf_get_keymap(bufnr, mode)) do
      if keymap.desc == desc then count = count + 1 end
    end
  end
  return count
end

t:test("capabilities: include completion deltas without loading completion", function()
  local capabilities = assert(vim.lsp.config["*"].capabilities)
  local completion = capabilities.textDocument.completion
  ---@diagnostic disable-next-line: need-check-nil
  local completion_item = completion.completionItem
  ---@diagnostic disable-next-line: need-check-nil
  t.assert_true(vim.list_contains(completion_item.resolveSupport.properties, "detail"), "resolve detail")
  ---@diagnostic disable-next-line: need-check-nil
  t.assert_true(vim.list_contains(completion_item.resolveSupport.properties, "data"), "resolve data")
  ---@diagnostic disable-next-line: need-check-nil
  t.assert_eq(1, completion_item.insertTextModeSupport.valueSet[1], "insert text mode support")
  ---@diagnostic disable-next-line: need-check-nil
  t.assert_true(vim.list_contains(completion.completionList.itemDefaults, "commitCharacters"), "item defaults")
  ---@diagnostic disable-next-line: need-check-nil
  t.assert_eq(1, completion.insertTextMode, "insert text mode")
  ---@diagnostic disable-next-line: need-check-nil
  t.assert_true(completion_item.snippetSupport, "snippet support")
  t.assert_eq(0, completion_loads, "completion load count")
end)

t:test("capabilities: refuse dynamic registration of the methods on_attach counts", function()
  local text_document = assert(vim.lsp.config["*"].capabilities).textDocument
  for _, name in ipairs({ "codeLens", "documentHighlight", "documentSymbol", "foldingRange", "inlayHint" }) do
    ---@diagnostic disable-next-line: need-check-nil
    t.assert_eq(false, text_document[name].dynamicRegistration, name)
  end
end)

t:test("keymaps: reconcile dynamic capability changes with bounded writes", function()
  local bufnr = new_buffer() ---@type integer
  local client = add_client(bufnr, "tailwindcss", generic_methods())
  local keymap_sets = 0 ---@type integer
  local keymap_dels = 0 ---@type integer
  local keymap_set = vim.keymap.set
  local keymap_del = vim.keymap.del
  t:patch_table(vim.keymap, "set", function(modes, ...)
    keymap_sets = keymap_sets + (type(modes) == "table" and #modes or 1)
    return keymap_set(modes, ...)
  end)
  t:patch_table(vim.keymap, "del", function(...)
    keymap_dels = keymap_dels + 1
    return keymap_del(...)
  end)

  keymap_sets = 0
  Event.on_attach(client, bufnr)

  t.assert_eq(3, keymap_sets, "initial generic mappings")
  t.assert_eq(0, count_desc(bufnr, "lsp: code action"), "code action before registration")
  t.assert_eq(0, count_desc(bufnr, "lsp: source action"), "source action before registration")

  keymap_sets = 0
  keymap_dels = 0
  local result = vim.lsp.handlers[Methods.client_registerCapability](nil, {
    registrations = { { id = "code-action", method = "textDocument/codeAction" } },
    ---@diagnostic disable-next-line: missing-fields
  }, { client_id = client.id })

  t.assert_eq(vim.NIL, result, "register handler result")
  t.assert_eq(10, keymap_sets, "registered mapping writes")
  t.assert_eq(3, keymap_dels, "registered mapping deletes")
  t.assert_eq(6, count_desc(bufnr, "lsp: code action"), "code action after registration")
  t.assert_eq(1, count_desc(bufnr, "lsp: source action"), "source action after registration")

  keymap_sets = 0
  keymap_dels = 0
  vim.lsp.handlers[Methods.client_registerCapability](nil, {
    registrations = { { id = "watcher", method = "workspace/didChangeWatchedFiles" } },
    ---@diagnostic disable-next-line: missing-fields
  }, { client_id = client.id })

  t.assert_eq(0, keymap_sets, "irrelevant registration writes")
  t.assert_eq(0, keymap_dels, "irrelevant registration deletes")

  keymap_sets = 0
  keymap_dels = 0
  vim.lsp.handlers[Methods.client_unregisterCapability](nil, {
    unregisterations = { { id = "code-action", method = "textDocument/codeAction" } },
    ---@diagnostic disable-next-line: missing-fields
  }, { client_id = client.id })

  t.assert_eq(3, keymap_sets, "unregistered mapping writes")
  t.assert_eq(10, keymap_dels, "unregistered mapping deletes")
  t.assert_eq(0, count_desc(bufnr, "lsp: code action"), "code action after unregistration")
  t.assert_eq(0, count_desc(bufnr, "lsp: source action"), "source action after unregistration")
end)

t:test("codelens: the refresh mapping requests lenses afresh even while they are enabled", function()
  local bufnr = new_buffer() ---@type integer
  local client = add_client(bufnr, "lens", { [Methods.textDocument_codeLens] = true })
  Event.on_attach(client, bufnr)
  local refresh ---@type function|nil
  for _, keymap in ipairs(vim.api.nvim_buf_get_keymap(bufnr, "n")) do
    if keymap.desc == "lsp: refresh & display codelens" then refresh = keymap.callback end
  end
  local calls = {} ---@type string[]
  t:patch_table(vim.lsp.codelens, "enable", function(enable, filter)
    calls[#calls + 1] = tostring(enable) .. "@" .. tostring(filter and filter.bufnr)
  end)

  assert(refresh, "refresh mapping")()
  t.assert_same({ "false@" .. bufnr, "true@" .. bufnr }, calls, "enable calls")
end)

t:test("keymaps: client-specific mappings win and detach restores fallback", function()
  local bufnr = new_buffer() ---@type integer
  local vtsls = add_client(bufnr, "vtsls")
  local tailwind = add_client(bufnr, "tailwindcss", generic_methods())

  Event.on_attach(vtsls, bufnr)
  Event.bindkeys(vtsls, bufnr, {
    {
      modes = { "n" },
      key = "gD",
      callback = function() end,
      desc = "lsp: go to source definition",
    },
    {
      modes = { "n" },
      key = "gR",
      callback = function() end,
      desc = "lsp: find all file references",
    },
  })
  Event.on_attach(tailwind, bufnr)

  t.assert_eq("lsp: go to source definition", map_desc(bufnr, "n", "gD"), "specific mapping priority")
  t.assert_eq("lsp: find all file references", map_desc(bufnr, "n", "gR"), "specific mapping")

  Event.on_detach(vtsls, bufnr)
  vtsls.attached_buffers[bufnr] = nil

  t.assert_eq("lsp: goto declaration", map_desc(bufnr, "n", "gD"), "generic fallback")
  t.assert_nil(map_desc(bufnr, "n", "gR"), "detached specific mapping")

  Event.on_detach(tailwind, bufnr)
  tailwind.attached_buffers[bufnr] = nil

  t.assert_nil(map_desc(bufnr, "n", "K"), "last detach hover")
  t.assert_nil(map_desc(bufnr, "n", "gD"), "last detach declaration")
  t.assert_nil(map_desc(bufnr, "n", "gK"), "last detach signature help")
end)

t:test("keymaps: K, gD and gK bind only where an attached client serves them", function()
  local bufnr = new_buffer() ---@type integer
  local client = add_client(bufnr, "dartls")
  Event.on_attach(client, bufnr)
  for _, lhs in ipairs({ "K", "gD", "gK" }) do
    t.assert_nil(map_desc(bufnr, "n", lhs), lhs .. " without the method")
  end

  -- Like dartls, a server may register hover only after attaching.
  vim.lsp.handlers[Methods.client_registerCapability](nil, {
    registrations = { { id = "hover", method = Methods.textDocument_hover } },
    ---@diagnostic disable-next-line: missing-fields
  }, { client_id = client.id })

  t.assert_eq("lsp: hover", map_desc(bufnr, "n", "K"), "K after the registration")
  t.assert_nil(map_desc(bufnr, "n", "gD"), "gD without declaration")
end)

t:test("attachment: the LspAttach event attaches each client once and LspDetach takes it back", function()
  local bufnr = new_buffer() ---@type integer
  local methods = generic_methods()
  methods[Methods.textDocument_documentSymbol] = true
  local client = add_client(bufnr, "lua_ls", methods)

  vim.api.nvim_exec_autocmds("LspAttach", { buf = bufnr, data = { client_id = client.id } })

  t.assert_eq(1, vim.b[bufnr].support_documentSymbol, "document symbol support")
  t.assert_eq("lsp: hover", map_desc(bufnr, "n", "K"), "hover mapping")

  -- Neovim fires the event while the client is still attached.
  vim.api.nvim_exec_autocmds("LspDetach", { buf = bufnr, data = { client_id = client.id } })
  client.attached_buffers[bufnr] = nil

  t.assert_eq(0, vim.b[bufnr].support_documentSymbol, "document symbol support after the detach")
  t.assert_nil(map_desc(bufnr, "n", "K"), "hover mapping after the detach")
end)

t:test("keymaps: the LspDetach event takes back what attaching the client set up", function()
  local bufnr = new_buffer() ---@type integer
  local vtsls = add_client(bufnr, "vtsls", generic_methods())
  Event.on_attach(vtsls, bufnr)
  Event.bindkeys(vtsls, bufnr, {
    { modes = { "n" }, key = "gR", callback = function() end, desc = "lsp: find all file references" },
  })
  t.assert_eq("lsp: find all file references", map_desc(bufnr, "n", "gR"), "client mapping")
  t.assert_eq("lsp: hover", map_desc(bufnr, "n", "K"), "hover before the detach")

  -- Neovim fires the event while the client is still attached.
  vim.api.nvim_exec_autocmds("LspDetach", { buf = bufnr, data = { client_id = vtsls.id } })
  vtsls.attached_buffers[bufnr] = nil

  t.assert_nil(map_desc(bufnr, "n", "gR"), "client mapping")
  t.assert_nil(map_desc(bufnr, "n", "K"), "hover")
end)

t:test("keymaps: generic and client mappings do not wait for Neovim's default gr* mappings", function()
  t.assert_true(vim.fn.maparg("grr", "n") ~= "", "default grr mapping")
  local bufnr = new_buffer() ---@type integer
  local vtsls = add_client(bufnr, "vtsls", { [Methods.textDocument_references] = true })

  Event.on_attach(vtsls, bufnr)
  Event.bindkeys(vtsls, bufnr, {
    { modes = { "n" }, key = "gR", callback = function() end, desc = "lsp: find all file references" },
  })

  for _, lhs in ipairs({ "gr", "gR" }) do
    local nowait = nil ---@type integer|nil
    for _, keymap in ipairs(vim.api.nvim_buf_get_keymap(bufnr, "n")) do
      if keymap.lhs == lhs then nowait = keymap.nowait end
    end
    t.assert_eq(1, nowait, lhs .. " nowait")
  end
end)

t:test("foldexpr: restores visible windows after the last folding client detaches", function()
  local bufnr = new_buffer() ---@type integer
  local original = vim.api.nvim_get_current_win() ---@type integer
  vim.api.nvim_win_set_buf(original, bufnr)
  vim.api.nvim_set_option_value("foldexpr", "v:lua.vim.treesitter.foldexpr()", { win = original, scope = "local" })

  local first = add_client(bufnr, "lua_ls", { ["textDocument/foldingRange"] = true })
  Event.on_attach(first, bufnr)
  local split = t:window(bufnr, { split = "below", win = original }) ---@type integer
  local second = add_client(bufnr, "vtsls", { ["textDocument/foldingRange"] = true })
  Event.on_attach(second, bufnr)

  Event.on_detach(first, bufnr)
  first.attached_buffers[bufnr] = nil
  Event.on_detach(second, bufnr)
  second.attached_buffers[bufnr] = nil

  local original_foldexpr = vim.api.nvim_get_option_value("foldexpr", { win = original, scope = "local" })
  local split_foldexpr = vim.api.nvim_get_option_value("foldexpr", { win = split, scope = "local" })

  t.assert_eq("v:lua.vim.treesitter.foldexpr()", original_foldexpr, "saved foldexpr")
  t.assert_eq("v:lua.vim.treesitter.foldexpr()", split_foldexpr, "buffer foldexpr fallback")
end)

t:test("foldexpr: uses native LSP folding and restores the previous provider", function()
  local bufnr = new_buffer() ---@type integer
  local winnr = vim.api.nvim_get_current_win() ---@type integer
  vim.api.nvim_win_set_buf(winnr, bufnr)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "local function example()", "  return true", "end", "" })
  vim.treesitter.start(bufnr, "lua")
  vim.api.nvim_set_option_value("foldexpr", "v:lua.vim.treesitter.foldexpr()", { win = winnr, scope = "local" })
  local client = add_client(bufnr, "lua_ls", { ["textDocument/foldingRange"] = true })

  Event.on_attach(client, bufnr)
  t.assert_eq("v:lua.vim.lsp.foldexpr()", vim.wo[winnr].foldexpr, "native expression")
  vim.api.nvim_exec_autocmds("BufWinEnter", { buf = bufnr, modeline = false })
  t.assert_eq("v:lua.vim.lsp.foldexpr()", vim.wo[winnr].foldexpr, "entry keeps the native expression")
  Event.on_detach(client, bufnr)
  t.assert_eq("v:lua.vim.treesitter.foldexpr()", vim.wo[winnr].foldexpr, "detach keeps syntax folds")
end)

t:test("foldexpr: a highlighter without fold queries still uses LSP", function()
  local bufnr = new_buffer() ---@type integer
  local winnr = vim.api.nvim_get_current_win() ---@type integer
  vim.api.nvim_win_set_buf(winnr, bufnr)
  vim.treesitter.start(bufnr, "lua")
  t:patch_table(vim.treesitter.query, "get", function()
    return nil
  end)
  local client = add_client(bufnr, "lua_ls", { ["textDocument/foldingRange"] = true })
  Event.on_attach(client, bufnr)
  t.assert_eq("v:lua.vim.lsp.foldexpr()", vim.wo[winnr].foldexpr, "missing fold query uses LSP")
end)

t:test("foldexpr: restores a hidden buffer when it re-enters a window", function()
  local bufnr = new_buffer() ---@type integer
  local other_bufnr = t:buffer() ---@type integer
  local winnr = vim.api.nvim_get_current_win() ---@type integer
  vim.api.nvim_win_set_buf(winnr, bufnr)
  vim.api.nvim_set_option_value("foldexpr", "v:lua.vim.treesitter.foldexpr()", { win = winnr, scope = "local" })

  local client = add_client(bufnr, "lua_ls", { ["textDocument/foldingRange"] = true })
  Event.on_attach(client, bufnr)
  vim.api.nvim_win_set_buf(winnr, other_bufnr)

  Event.on_detach(client, bufnr)
  client.attached_buffers[bufnr] = nil
  vim.api.nvim_win_set_buf(winnr, bufnr)
  local restored = vim.api.nvim_get_option_value("foldexpr", { win = winnr, scope = "local" })

  t.assert_eq("v:lua.vim.treesitter.foldexpr()", restored, "hidden buffer foldexpr")
end)

for _, detach_hidden in ipairs({ false, true }) do
  t:test("foldexpr: restores an explicit zero, hidden detach: " .. tostring(detach_hidden), function()
    local bufnr = new_buffer() ---@type integer
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "local function example()", "  return true", "end" })
    vim.treesitter.start(bufnr, "lua")
    local winnr = vim.api.nvim_get_current_win() ---@type integer
    vim.api.nvim_win_set_buf(winnr, bufnr)
    vim.api.nvim_set_option_value("foldexpr", "0", { win = winnr, scope = "local" })
    local client = add_client(bufnr, "lua_ls", { ["textDocument/foldingRange"] = true })
    Event.on_attach(client, bufnr)
    t.assert_eq("v:lua.vim.lsp.foldexpr()", vim.wo[winnr].foldexpr, "native owner")
    if detach_hidden then
      local other_bufnr = t:buffer() ---@type integer
      vim.api.nvim_win_set_buf(winnr, other_bufnr)
    end
    Event.on_detach(client, bufnr)
    client.attached_buffers[bufnr] = nil
    vim.api.nvim_win_set_buf(winnr, bufnr)
    t.assert_eq("0", vim.wo[winnr].foldexpr, "explicit zero restored despite an active highlighter")
  end)
end

for _, has_folds in ipairs({ true, false }) do
  t:test("foldexpr: hidden attachment restores available syntax, folds query: " .. tostring(has_folds), function()
    local bufnr = new_buffer() ---@type integer
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "local function example()", "  return true", "end" })
    vim.treesitter.start(bufnr, "lua")
    -- stylua: ignore
    if not has_folds then
      t:patch_table(vim.treesitter.query, "get", function()
        return nil
      end)
    end
    local client = add_client(bufnr, "lua_ls", { ["textDocument/foldingRange"] = true })
    Event.on_attach(client, bufnr)
    local winnr = vim.api.nvim_get_current_win() ---@type integer
    vim.api.nvim_set_option_value("foldexpr", "0", { win = winnr, scope = "local" })
    vim.api.nvim_win_set_buf(winnr, bufnr)
    t.assert_eq("v:lua.vim.lsp.foldexpr()", vim.wo[winnr].foldexpr, "native expression on first display")
    Event.on_detach(client, bufnr)
    client.attached_buffers[bufnr] = nil
    local expected = has_folds and "v:lua.vim.treesitter.foldexpr()" or "0"
    t.assert_eq(expected, vim.wo[winnr].foldexpr, "hidden attachment uses only available syntax folds")
  end)
end

t:test("inlay hints: show from attach for a server that registers them once initialized when allowed", function()
  local calls = {} ---@type string[]
  t:patch_table(vim.lsp.inlay_hint, "enable", function(enable, filter)
    calls[#calls + 1] = tostring(enable) .. "@" .. tostring(filter.bufnr)
  end)
  local bufnr = new_buffer(true) ---@type integer
  -- Like dartls, the server declares inlay hints in its initialize result only when the client refuses dynamic
  -- registration; otherwise it registers them after on_attach has run.
  local capabilities = assert(vim.lsp.config["*"].capabilities)
  local inlay_hint = capabilities.textDocument.inlayHint --[[@as lsp.InlayHintClientCapabilities]]
  local declared = inlay_hint.dynamicRegistration ~= true ---@type boolean
  local client = add_client(bufnr, "dartls", { [Methods.textDocument_inlayHint] = declared })
  Event.on_attach(client, bufnr)
  if not declared then
    vim.lsp.handlers[Methods.client_registerCapability](nil, {
      registrations = { { id = "inlay-hint", method = Methods.textDocument_inlayHint } },
      ---@diagnostic disable-next-line: missing-fields
    }, { client_id = client.id })
  end

  t.assert_eq(1, vim.b[bufnr].support_inlayhint, "inlay hint support")
  t.assert_same({ "true@" .. bufnr }, calls, "inlay hint calls")
end)

t:test("inlay hints: pause in the buffer being typed in and resume once the mode settles outside typing", function()
  local switch = true ---@type boolean
  bootstrap.with_global(t, "dot", {
    context = {
      lsp = {
        inlay_hints = {
          snapshot = function()
            return switch
          end,
        },
      },
    },
  })
  local names = {} ---@type table<integer, string>
  local calls = {} ---@type string[]
  t:patch_table(vim.lsp.inlay_hint, "enable", function(enable, filter)
    calls[#calls + 1] = tostring(enable) .. "@" .. (names[filter.bufnr] or tostring(filter.bufnr))
  end)
  t:patch_table(vim.lsp._changetracking, "flush", function(_, bufnr)
    calls[#calls + 1] = "flush@" .. (names[bufnr] or tostring(bufnr))
  end)
  local showmode = vim.o.showmode ---@type boolean
  vim.o.showmode = false
  t:defer(function()
    vim.o.showmode = showmode
  end)
  local previous_bufnr = vim.api.nvim_get_current_buf() ---@type integer
  t:defer(function()
    if vim.api.nvim_buf_is_valid(previous_bufnr) then vim.api.nvim_set_current_buf(previous_bufnr) end
  end)
  local bufnrs = {} ---@type integer[]
  for index, name in ipairs({ "a", "b", "c" }) do
    local bufnr = new_buffer(true) ---@type integer
    bufnrs[index] = bufnr
    names[bufnr] = name
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "alpha beta gamma" })
  end
  local a, b, c = bufnrs[1], bufnrs[2], bufnrs[3] ---@type integer, integer, integer
  local methods = { [Methods.textDocument_inlayHint] = true }
  -- Keys run without waiting for input, so the mode only settles where `settle` lets queued callbacks run,
  -- and every key is pending unless `typed` says it was typed.
  local settle = "<Cmd>lua vim.wait(20)<CR>" ---@type string
  local typed = false ---@type boolean
  local state = vim.fn.state
  t:patch_table(vim.fn, "state", function(what)
    return typed and "" or state(what)
  end)
  t:patch_global("__spec_mark", function()
    calls[#calls + 1] = "mark"
  end)
  ---@param keys                        string
  ---@return nil
  local function type_keys(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "xt", false)
    vim.wait(20)
  end

  vim.api.nvim_set_current_buf(a)
  Event.on_attach(add_client(a, "lua_ls", methods), a)
  Event.on_attach(add_client(b, "lua_ls", methods), b)
  -- Pending keys such as a mapping or a repeat pass through Insert mode, or pause once it settles.
  type_keys("A;<Esc>")
  type_keys(".")
  type_keys("A" .. settle .. "<Esc>")
  -- A typed key pauses at once.
  typed = true
  type_keys("i<Cmd>lua __spec_mark()<CR><Esc>")
  -- CTRL-C leaves Insert mode without InsertLeave.
  type_keys("i<C-c>")
  -- Mappings and scroll animations pass through Normal mode while typing.
  type_keys("i<Cmd>normal! w<CR>" .. settle .. "<Esc>")
  type_keys("i<C-o>zz" .. settle .. "<Esc>")
  -- An operator waiting for its motion after CTRL-O passes back to typing, and so does the one Visual
  -- command of CTRL-O in Select mode, here the `settle` right after it.
  vim.keymap.set("o", "<F5>", function()
    vim.wait(20)
    return "w"
  end, { expr = true })
  t:defer(function()
    vim.keymap.del("o", "<F5>")
  end)
  type_keys("i<C-o>d<F5>" .. settle .. "<Esc>")
  type_keys("gh<C-o>" .. settle .. settle .. "<Esc>")
  -- An insert-mode mapping switches buffers; typing continues in the other one.
  type_keys("i<Cmd>buffer " .. b .. "<CR>" .. settle .. "<Esc>")
  -- A client attaching mid-insert starts paused.
  vim.api.nvim_set_current_buf(c)
  t:patch_global("__spec_attach_c", function()
    Event.on_attach(add_client(c, "lua_ls", methods), c)
  end)
  type_keys("i<Cmd>lua __spec_attach_c()<CR><Esc>")
  -- With the workspace switch off nothing is paused or resumed.
  switch = false
  type_keys("i<Esc>")

  local expected = {
    "true@a,true@b", -- attach
    "false@a,flush@a,true@a", -- pending keys staying in Insert mode
    "false@a,mark,flush@a,true@a", -- a typed key
    "false@a,flush@a,true@a", -- CTRL-C
    "false@a,flush@a,true@a", -- :normal! while typing
    "false@a,flush@a,true@a", -- CTRL-O
    "false@a,flush@a,true@a", -- an operator after CTRL-O
    "false@a,flush@a,true@a", -- CTRL-O in Select mode
    "false@a,flush@a,true@a,false@b,flush@b,true@b", -- switching buffers while typing
    "false@c,flush@c,true@c", -- attaching mid-insert
  } ---@type string[]
  t.assert_eq(table.concat(expected, ","), table.concat(calls, ","), "inlay hint calls")
end)

t:test("display switches: inlay hints follow the switch without stopping clients and keep a typing pause", function()
  t:defer(function()
    switches.inlay_hints = true
  end)
  local names = {} ---@type table<integer, string>
  local calls = {} ---@type string[]
  t:patch_table(vim.lsp.inlay_hint, "enable", function(enable, filter)
    calls[#calls + 1] = tostring(enable) .. "@" .. names[filter.bufnr]
  end)
  t:patch_table(vim.lsp._changetracking, "flush", function() end)
  local previous_bufnr = vim.api.nvim_get_current_buf() ---@type integer
  t:defer(function()
    if vim.api.nvim_buf_is_valid(previous_bufnr) then vim.api.nvim_set_current_buf(previous_bufnr) end
  end)
  local stops = 0 ---@type integer
  local bufnrs = {} ---@type integer[]
  for index, name in ipairs({ "a", "b" }) do
    local bufnr = new_buffer(true) ---@type integer
    bufnrs[index] = bufnr
    names[bufnr] = name
    local client = add_client(bufnr, "lua_ls", { [Methods.textDocument_inlayHint] = true })
    function client:stop()
      stops = stops + 1
    end
    Event.on_attach(client, bufnr)
  end

  -- Typing in `a` pauses its hints.
  vim.api.nvim_set_current_buf(bufnrs[1])
  vim.api.nvim_exec_autocmds("ModeChanged", { pattern = "n:i", modeline = false })
  set_switch("inlay_hints", false)
  set_switch("inlay_hints", true)
  -- Once typing stops, the reconcile resumes `a`.
  local before = #calls
  vim.api.nvim_exec_autocmds("ModeChanged", { pattern = "i:n", modeline = false })
  t.wait_until(function()
    return #calls > before
  end, 5000, "the reconcile did not run once typing stopped")

  local expected = {
    "true@a,true@b", -- attach
    "false@a", -- typing pause
    "false@a,false@b", -- switch off
    "true@b", -- switch on; the paused buffer waits
    "true@a", -- typing stopped
  } ---@type string[]
  t.assert_eq(table.concat(expected, ","), table.concat(calls, ","), "inlay hint calls")
  t.assert_eq(0, stops, "client stops")
end)

t:test("display switches: code lenses follow the switch in normal buffers without stopping clients", function()
  t:defer(function()
    switches.code_lens = true
  end)
  local normal = new_buffer(true) ---@type integer
  local scratch = new_buffer() ---@type integer
  local calls = {} ---@type string[]
  t:patch_table(vim.lsp.codelens, "enable", function(enable, filter)
    calls[#calls + 1] = tostring(enable) .. "@" .. (filter.bufnr == normal and "normal" or "scratch")
  end)
  local stops = 0 ---@type integer
  for _, bufnr in ipairs({ normal, scratch }) do
    local client = add_client(bufnr, "lens", { [Methods.textDocument_codeLens] = true })
    function client:stop()
      stops = stops + 1
    end
    Event.on_attach(client, bufnr)
  end

  set_switch("code_lens", false)
  set_switch("code_lens", true)

  t.assert_same({ "true@normal", "false@normal", "true@normal" }, calls, "code lens calls")
  t.assert_eq(0, stops, "client stops")
end)

t:test("document colors: only servers reporting hex literals drop their colors", function()
  local disabled = {} ---@type string[]
  t:patch_table(vim.lsp.document_color, "enable", function(enable, filter)
    if enable == false then
      disabled[#disabled + 1] = vim.lsp.get_client_by_id(filter.client_id).name .. "@" .. tostring(filter.bufnr)
    end
  end)
  local bufnr = new_buffer(true) ---@type integer

  local methods = { [Methods.textDocument_documentColor] = true }
  for _, name in ipairs({ "lua_ls", "jsonls", "cssls", "tailwindcss", "dartls" }) do
    Event.on_attach(add_client(bufnr, name, methods), bufnr)
  end
  local b = tostring(bufnr) ---@type string
  t.assert_eq("lua_ls@" .. b .. ",jsonls@" .. b, table.concat(disabled, ","), "per-client colors")
end)

t:run()

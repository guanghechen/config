local harness = require("__test__.support.harness")
require("ark.bootstrap").setup()

local t = harness.new()
local Tree = assert(loadfile("lua/era/dressing/whichkey/tree.lua"))()
t:patch_table(era.dressing.whichkey, "tree", Tree)
local State = assert(loadfile("lua/era/dressing/whichkey/state.lua"))()
t:patch_table(era.dressing.whichkey, "state", State)
local Input = assert(loadfile("lua/era/dressing/whichkey/input.lua"))()
t:patch_table(era.dressing.whichkey, "input", Input)

---@return integer
local function new_buffer()
  local bufnr = t:buffer(nil, { current = true })
  t:defer(function()
    State.disable()
    Input.detach(bufnr, "n")
    State.buf_trees[bufnr] = nil
    State.suspended[bufnr .. ":n"] = nil
  end)
  return bufnr
end

t:test("suspend, resume and disable preserve a mapping that replaced a trigger", function()
  local bufnr = new_buffer()
  State.enable()
  t.assert_eq("wk-trigger", vim.fn.maparg("z", "n", false, true).desc)
  State.suspend(bufnr, "n")
  t.assert_nil(vim.fn.maparg("z", "n", false, true).desc, "owned trigger is removed")
  State.resume(bufnr, "n")
  t.assert_eq("wk-trigger", vim.fn.maparg("z", "n", false, true).desc, "owned trigger can resume")

  local calls = 0
  ---@return nil
  local callback = function()
    calls = calls + 1
  end
  vim.keymap.set("n", "z", callback, { buf = bufnr, nowait = true, desc = "buffer z" })
  State.suspend(bufnr, "n")
  t.assert_eq(callback, vim.fn.maparg("z", "n", false, true).callback, "suspend keeps the replacement")
  State.resume(bufnr, "n")
  t.assert_eq(callback, vim.fn.maparg("z", "n", false, true).callback, "resume keeps the replacement")
  State.disable()
  t.assert_eq(callback, vim.fn.maparg("z", "n", false, true).callback, "disable keeps the replacement")
  vim.api.nvim_feedkeys("z", "xt", false)
  t.assert_eq(1, calls, "the native mapping still executes")
end)

t:test("trigger attachment checks the target buffer instead of the current buffer", function()
  local bufnr = new_buffer()
  ---@return nil
  local callback = function() end
  vim.keymap.set("n", "z", callback, { buf = bufnr, nowait = true, desc = "buffer z" })
  new_buffer()
  Input.__bind__(bufnr, "n", "z", "z")
  local mapping = State.__get_keymap__(bufnr, "n", "z")
  t.assert_true(mapping ~= nil and mapping.callback == callback, "the background mapping is preserved")
end)

t:test("attaching reads each mode's mappings once and leaves mapped keys alone", function()
  local bufnr = new_buffer()
  ---@return nil
  local callback = function() end
  vim.keymap.set("n", "z", callback, { buf = bufnr, nowait = true, desc = "buffer z" })
  for _, lhs in ipairs({ "gX1", "]X1" }) do
    vim.keymap.set("n", lhs, function() end, { desc = "spec prefix" })
    t:defer(function()
      pcall(vim.keymap.del, "n", lhs)
    end)
  end
  State.enable()
  Input.detach(bufnr, "n")

  local reads = {} ---@type table<string, integer>
  for name, mode_arg in pairs({ nvim_get_keymap = 1, nvim_buf_get_keymap = 2 }) do
    local original = vim.api[name]
    t:patch_table(vim.api, name, function(...)
      local key = name .. ":" .. select(mode_arg, ...)
      reads[key] = (reads[key] or 0) + 1
      return original(...)
    end)
  end
  Input.attach(bufnr)

  local bound = {} ---@type table<string, boolean>
  for _, trigger in pairs(Input.triggers) do
    if trigger.bufnr == bufnr and trigger.mode == "n" then
      bound[trigger.trigger_key] = true
    end
  end
  for key, count in pairs(reads) do
    t.assert_eq(1, count, key .. " is read once per attach")
  end
  t.assert_eq(1, reads["nvim_get_keymap:n"], "normal mode mappings are read")
  t.assert_true(bound["g"] and bound["]"], "prefix triggers are bound")
  t.assert_nil(bound["z"], "no trigger over the buffer mapping")
  t.assert_eq(callback, vim.fn.maparg("z", "n", false, true).callback, "the buffer mapping is preserved")
end)

---@class era.dressing.whichkey.input.test.ILoop
---@field prefixes                      string[] Prefixes looked up in the which-key tree, in order.
---@field reads                         integer Keys read.
---@field executed                      era.dressing.whichkey.INode|false The node executed, if any.
---@field executed_keys                 ?string The keys it was executed with.
---@field stopped                       boolean Whether the input stopped.

-- Runs the input loop from the prefix "g" with "s" as the only key typed next and `node` as every prefix's node;
-- `get_keymap`, when given, replaces the native mapping lookup.
---@param node                          era.dressing.whichkey.INode
---@param get_keymap                    ?fun(bufnr: integer, mode: string, lhs: string): table|nil
---@return era.dressing.whichkey.input.test.ILoop
local function loop(node, get_keymap)
  ---@type era.dressing.whichkey.input.test.ILoop
  local result = { prefixes = {}, reads = 0, executed = false, stopped = false }
  t:patch_table(vim.fn, "getcharstr", function()
    result.reads = result.reads + 1
    if result.reads == 1 then
      return "s"
    end
    error("no further key")
  end)
  t:patch_table(State, "get_node", function(keys)
    result.prefixes[#result.prefixes + 1] = keys
    return node
  end)
  if get_keymap ~= nil then
    t:patch_table(State, "__get_keymap__", get_keymap)
  end
  t:patch_table(State, "keys", "")
  t:patch_table(State, "show_popup", false)
  t:patch_table(Input, "__cancel_delay__", function() end)
  t:patch_table(Input, "__reschedule_popup__", function() end)
  t:patch_table(Input, "__is_timedout__", function()
    return false
  end)
  t:patch_table(Input, "__execute__", function(actual_node, keys)
    result.executed, result.executed_keys = actual_node, keys
  end)
  t:patch_table(Input, "stop", function()
    result.stopped = true
  end)

  Input.__loop__("g")
  return result
end

---@return nil
local function declared_keymap()
  error("a declared action does not look up a native mapping")
end

t:test("exact nowait mapping executes without reading a third key", function()
  local bufnr = t:buffer() ---@type integer
  vim.keymap.set("n", "gs", function() end, {
    buf = bufnr,
    desc = "diffview: stage",
    nowait = true,
  })
  local node = {
    key = "s",
    lhs = "gs",
    desc = "diffview: stage",
    is_group = true,
    children = {},
  } ---@type era.dressing.whichkey.INode
  t:patch_table(State, "bufnr", bufnr)
  t:patch_table(State, "mode", "n")

  local result = loop(node)

  t.assert_eq(1, result.reads, "input count")
  for _, prefix in ipairs(result.prefixes) do
    t.assert_eq("gs", prefix, "resolved prefix")
  end
  t.assert_true(result.executed == node, "passthrough executed")
  t.assert_eq("gs", result.executed_keys, "executed keys")
end)

t:test("group-only prefix still waits for a child key", function()
  local node = {
    key = "s",
    lhs = "gs",
    desc = "surround",
    is_group = true,
    children = {},
  } ---@type era.dressing.whichkey.INode

  local result = loop(node, function()
    return nil
  end)

  t.assert_eq(2, result.reads, "group waits for child")
  t.assert_false(result.executed, "group is not executed as a mapping")
  t.assert_true(result.stopped, "input stops after child read fails")
end)

t:test("a declared action without nowait runs when no longer key starts with it", function()
  local node = { key = "s", lhs = "gs", desc = "surround", action = function() end, children = {} }

  local result = loop(node --[[@as era.dressing.whichkey.INode]], declared_keymap)

  t.assert_eq(1, result.reads, "input count")
  t.assert_true(result.executed == node, "declared action executed")
end)

t:test("a declared action without nowait waits for the next key when longer keys start with it", function()
  local child = { key = "a", lhs = "gsa", desc = "add", children = {} }
  local node = { key = "s", lhs = "gs", desc = "surround", action = function() end, children = { a = child } }

  local result = loop(node --[[@as era.dressing.whichkey.INode]], declared_keymap)

  t.assert_eq(2, result.reads, "the prefix waits for a child")
  t.assert_false(result.executed, "the action waits for the next key")
  t.assert_true(result.stopped, "input stops after the child read fails")
end)

t:test("a mapping with special keys stays under its own keys, and triggers stay on typed prefixes", function()
  local bufnr = new_buffer()
  for _, lhs in ipairs({ "<C-w>X1", "<C-a>X1" }) do
    vim.keymap.set("n", lhs, function() end, { desc = "special prefix" })
    t:defer(function()
      pcall(vim.keymap.del, "n", lhs)
    end)
  end
  State.enable()

  local tree = assert(State.buf_trees[bufnr].n)
  t.assert_nil(Tree.find(tree, "<lt>"), "no group for a literal <")
  t.assert_true(Tree.find(tree, "<C-W>X1") ~= nil, "the mapping under <C-W>")
  local bound = {} ---@type table<string, true>
  for _, trigger in pairs(Input.triggers) do
    if trigger.bufnr == bufnr then
      bound[trigger.mode .. " " .. trigger.trigger_key] = true
    end
  end
  t.assert_true(bound["n g"] ~= nil, "a typed prefix keeps its trigger")
  for key in pairs(bound) do
    t.assert_true(key:match("^[nx] ") ~= nil, "a trigger outside Normal and Visual mode: " .. key)
  end
  for _, key in ipairs({ "n <lt>", "n <", "n <C-W>", "n <C-A>" }) do
    -- <C-W> and <C-A> run their own commands once 'timeoutlen' passes; a trigger would wait instead.
    t.assert_nil(bound[key], key)
  end
end)

t:test("passed-through keys get no register prefix that 'clipboard' does not name", function()
  local has = vim.fn.has
  t:patch_table(vim.fn, "has", function(feature)
    return feature == "clipboard" and 1 or has(feature)
  end)
  local clipboard = vim.api.nvim_get_option_value("clipboard", {}) ---@type string
  t:defer(function()
    vim.api.nvim_set_option_value("clipboard", clipboard, {})
  end)
  vim.api.nvim_set_option_value("clipboard", "", {})
  local fed = {} ---@type string[]
  t:patch_table(vim.api, "nvim_feedkeys", function(keys)
    fed[#fed + 1] = keys
  end)

  Input.__feed_with_context__("<lt>x", "s")
  t.assert_same({ "<x" }, fed, "keys typed over a selection")
end)

for _, case in ipairs({
  { name = "a key a proxy group does not map goes to the proxy prefix", proxy = "<c-w>", expected = "<c-w>v" },
  { name = "a key a plain group does not map is typed as it is", proxy = nil, expected = "gwv" },
}) do
  t:test(case.name, function()
    local group = { key = "w", lhs = "gw", desc = "window", is_group = true, proxy = case.proxy, children = {} }
    local reads = 0 ---@type integer
    t:patch_table(vim.fn, "getcharstr", function()
      reads = reads + 1
      if reads == 1 then
        return "v"
      end
      error("no further key")
    end)
    t:patch_table(State, "get_node", function(keys)
      return keys == "gw" and group or nil
    end)
    t:patch_table(State, "keys", "")
    t:patch_table(State, "show_popup", false)
    t:patch_table(Input, "__cancel_delay__", function() end)
    t:patch_table(Input, "__is_timedout__", function()
      return false
    end)
    local executed = {} ---@type string[]
    t:patch_table(Input, "__execute__", function(_, keys)
      executed[#executed + 1] = keys
    end)

    Input.__loop__("gw")
    t.assert_same({ case.expected }, executed, "executed keys")
  end)
end

t:run()

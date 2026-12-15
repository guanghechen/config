---@diagnostic disable-next-line: unused-local
local __module_name__ = "__test__.specs.era.keystroke.cmp._support.behavior_trace" ---@type string

local UI = require("__test__.support.ui")
local M = {}

-- How long a step keeps waiting for its expected state once its observation window has passed: the shared floor for
-- a positive wait, which only bounds a failure.
local SETTLE_MS = 5000 ---@type integer

---@param expected                      ?table
---@param state                         table
---@return boolean
local function reached(expected, state)
  for key, value in pairs(expected or {}) do
    if not vim.deep_equal(value, state[key]) then
      return false
    end
  end
  return true
end

---Runs a case step by step and returns each step's state. A step waits its observation window (`wait_ms`, 100 ms by
---default), so states that must not appear have time to; it then keeps polling until the step reaches its `expect`
---fields, so slow but correct work does not fail under load.
---@param options                       table
---@param case                          table
---@return table[]
function M.run(options, case)
  local ui = UI.new()
  local redraws = {} ---@type table[]
  ui.on_redraw = function(events)
    redraws[#redraws + 1] = events
  end
  local step_index = 0
  local states = {}
  local ok, err = xpcall(function()
    ui:start({ width = 120, height = 40, ui = { ext_multigrid = true } })
    ui:lua(
      [[
      local options = ...
      require('__test__.specs.era.keystroke.cmp._support.behavior').setup(options)
    ]],
      vim.tbl_extend("force", case.options or {}, options)
    )
    vim.wait(50)
    for index, step in ipairs(case.steps) do
      step_index = index
      local keys = type(step) == "string" and step or step.keys
      if keys ~= nil then
        ui:rpc("nvim_input", keys)
      elseif step.action == "cancel" then
        ui:lua("require('__test__.specs.era.keystroke.cmp._support.behavior').cmp.cancel()")
      end
      vim.wait(type(step) == "table" and step.wait_ms or 100)
      local snapshot = "return require('__test__.specs.era.keystroke.cmp._support.behavior').snapshot()"
      local state = ui:lua(snapshot)
      local deadline = vim.uv.hrtime() + SETTLE_MS * 1e6
      while not reached((case.expect or {})[index], state) and vim.uv.hrtime() < deadline do
        vim.wait(10)
        state = ui:lua(snapshot)
      end
      assert(state.errmsg == "", state.errmsg)
      assert(#state.notices == 0, vim.inspect(state.notices))
      states[#states + 1] = state
    end
  end, debug.traceback)
  if not ok then
    -- The error carries what explains the failure; a file would go with the suite's temporary directory.
    local mode_ok, mode = pcall(ui.rpc, ui, "nvim_get_mode")
    err = table.concat({
      tostring(err),
      string.format("case %q, step %d", case.name, step_index),
      "mode: " .. vim.inspect(mode_ok and mode or nil),
      "stderr: " .. vim.inspect(ui.stderr),
      "last redraws: " .. vim.inspect(vim.list_slice(redraws, math.max(1, #redraws - 20))),
    }, "\n")
  end
  ui:close()
  assert(ok, err)
  return states
end

---Registers a case per behavior case; each asserts the fields its `expect` lists for every step.
---@param t                             __test__.support.Harness
---@param cases                         table[]
---@return nil
function M.check(t, cases)
  for _, case in ipairs(cases) do
    t:test(case.name, function()
      local states = M.run({ root = assert(vim.uv.cwd()) }, case)
      for step, fields in pairs(case.expect) do
        for key, value in pairs(fields) do
          t.assert_same(value, states[step][key], string.format("step %d %s", step, key))
        end
      end
    end)
  end
end

return M

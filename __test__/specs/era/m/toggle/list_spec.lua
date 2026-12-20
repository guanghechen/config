local harness = require("__test__.support.harness")
require("ark.bootstrap").setup()

local t = harness.new()

---@param callback                      function
---@param name                          string
---@return any
local function get_upvalue(callback, name)
  for index = 1, 100 do
    local upvalue_name, value = debug.getupvalue(callback, index)
    if upvalue_name == nil then
      break
    end
    if upvalue_name == name then
      return value
    end
  end
  error("missing upvalue: " .. name)
end

t:test("every :Ftoggle completion names a toggle", function()
  local items = get_upvalue(require("era.m.toggle.list").list, "toggle_item_map") ---@type table<string, table>
  local missing = {} ---@type string[]
  for _, name in ipairs(dot.var.toggler) do
    if items[name] == nil then
      missing[#missing + 1] = name
    end
  end
  t.assert_same({}, missing, "completions without a toggle")
end)

t:run()

---@diagnostic disable-next-line: unused-local
local __module_name__ = "stl.c.input_history" ---@type string

---A History that keeps each input once: pushing an input moves it to the top.
---@class stl.c.InputHistory : stl.c.History
local M = {}
M.__index = M
setmetatable(M, { __index = stl.c.History })

---@param props                         stl.c.history.IProps
---@return stl.c.InputHistory
function M.new(props)
  local self = setmetatable(stl.c.History.new(props), M)
  ---@cast self                         stl.c.InputHistory
  self.fullname = string.format("%s -> %s", props.name, __module_name__)
  return self
end

---@param props                         stl.c.history.IDeserializeProps
---@return stl.c.InputHistory
function M.deserialize(props)
  local self = setmetatable(stl.c.History.deserialize(props), M)
  ---@cast self                         stl.c.InputHistory
  self.fullname = string.format("%s -> %s", props.name, __module_name__)
  return self
end

---@param params                        stl.c.history.IForkParams
---@return stl.c.InputHistory
function M:fork(params)
  local instance = setmetatable(stl.c.History.fork(self, params), M)
  ---@cast instance                     stl.c.InputHistory
  instance.fullname = string.format("%s -> %s", params.name, __module_name__)
  return instance
end

---@param element                       stl.t.T
---@return nil
function M:push(element)
  local present = self._stack:at(self._present) ---@type stl.t.T|nil
  if present ~= nil and self.equals(present, element) then
    return
  end

  local stack = self._stack ---@type stl.c.CircularQueue
  self:rearrange(function(item)
    return not self.equals(item, element)
  end)
  stack:enqueue(element)
  self._present = stack:size()
end

return M

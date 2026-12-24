local async = require("ux.treeview.async")

---@class ux.treeview.Task
---@field _state                        ux.treeview.State
---@field token                         string
local M = {}
M.__index = M

---@param state                         ux.treeview.State
---@param token                         string
---@return ux.treeview.Task
function M.new(state, token)
  return setmetatable({ _state = state, token = token }, M)
end

---@param retry                         ?boolean Retry failed ordinary children slots needed by this task.
---@return stl.c.Future
function M:prepare_sources(retry)
  return self._state:dispatch({ kind = "prepare_sources", lock = self.token, retry = retry })
end

---@return stl.c.Future
function M:unlock()
  return async.run(self._state._native:unlock_selection(self.token))
end

return M

---@class era.dressing.hipattern.rule.IModule
---@field public match                  fun(line: string, filetype: string): era.dressing.hipattern.IDecoration[]

---@class era.dressing.hipattern.rule
local M = {}

---@type era.dressing.hipattern.rule.IModule[]
M.all = {
  require("era.dressing.hipattern.rule.keyword"),
  require("era.dressing.hipattern.rule.color"),
  require("era.dressing.hipattern.rule.tailwind"),
  require("era.dressing.hipattern.rule.markdown"),
}

return M

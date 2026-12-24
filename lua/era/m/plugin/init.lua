local State = require("era.m.plugin.state")

---@class era.m.plugin
local M = {}

---@param specs                         era.m.plugin.IPluginSpec[]
---@return nil
function M.setup(specs)
  State.setup(specs)

  if #specs > 0 then
    require("era.m.plugin.loader").setup(specs)
  end

  vim.api.nvim_create_user_command("Plugin", function()
    M.show()
  end, {
    desc = "Open plugin info window",
  })
end

---@return nil
function M.show()
  require("era.m.plugin.view").show()
end

---@param name                          string
---@return nil
function M.load(name)
  require("era.m.plugin.loader").load(name)
end

return M

---@class era.m.notepad.__mods
local __mods = {
  action = "era.m.notepad.action",
  state = "era.m.notepad.state",
  Store = "era.m.notepad.store",
  View = "era.m.notepad.view",
}

---@class era.m.notepad
---@field public __mods                 era.m.notepad.__mods
---@field public action                 era.m.notepad.action
---@field public state                  era.m.notepad.state
---@field public Store                  era.m.notepad.Store
---@field public View                   era.m.notepad.View
local M = setmetatable({
  __mods = __mods,
}, {
  __index = function(t, k)
    local mod = __mods[k] ---@type string|nil
    if mod == nil then
      return rawget(t, k)
    end
    return require(mod)
  end,
})

-- Feature loading precedes its buffers' FileType events while staying off the startup path.
vim.treesitter.language.register("markdown", stl.filetype.NOTEPAD)

return M

---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.m.image.env" ---@type string

-- Images are drawn through kitty's Unicode placeholders, which kitty, Ghostty and yui's terminal implement. yui comes
-- first: it may inherit kitty's or Ghostty's variables from the shell that started it, and unlike them it reads no files.
local terminal_name = nil ---@type string|nil
if stl.env.IS_YUI then
  terminal_name = "yui"
elseif stl.env.IS_KITTY then
  terminal_name = "kitty"
elseif stl.env.IS_GHOSTTY then
  terminal_name = "ghostty"
end

---@class era.m.image.env
---@field public name                    string
---Whether images go within the graphics sequences (direct transmission) rather than as the paths of their files: yui's
---terminal runs in a page, which reads no files.
---@field public direct                  boolean
---@field public remote                  boolean
---@field public supported               boolean
---@field public transform               ?fun(data: string): string
local M = {
  name = terminal_name or "",
  direct = terminal_name == "yui",
  remote = false,
  supported = terminal_name ~= nil,
}

if stl.env.IS_TMUX then
  M.name = M.name ~= "" and (M.name .. "/tmux") or "tmux"
  M.transform = function(data)
    return ("\027Ptmux;" .. data:gsub("\027", "\027\027")) .. "\027\\"
  end
end

return M

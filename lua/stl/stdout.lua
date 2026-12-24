local colors = {
  reset = "\27[0m",
  red = "\27[31m",
  bold = "\27[1m",
}

---@class stl.stdout
local M = {}

---Log a message with color and prefix
---@param color                         string ANSI color code
---@param prefix                        string Icon or prefix text
---@param message                       string Message to log
function M.log(color, prefix, message)
  io.write(colors.bold .. color .. prefix .. colors.reset .. " " .. message .. "\n")
  io.flush()
end

---Log an error message
---@param prefix                        string Icon or prefix text
---@param message                       string Message to log
function M.error(prefix, message)
  M.log(colors.red, prefix, message)
end

return M

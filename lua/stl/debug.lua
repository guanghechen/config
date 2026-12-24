---@class stl.debug
local M = {}

---@param message                       ?unknown
---@return string
local function format_message(message)
  if message == nil then
    return "nil"
  end

  if type(message) == "string" then
    return message
  end

  if type(message) == "boolean" then
    return message and "true" or "false"
  end

  if type(message) == "number" then
    return tostring(message)
  end

  return string.format("```json\n%s\n```", vim.inspect(message))
end

---@param title                         string|unknown
---@param message                       ?unknown
function M.log_silent(title, message)
  local text_title, text_content = "", "" ---@type string, string
  if type(title) == "string" then
    text_title = title
    text_content = format_message(message)
  else
    text_title = "debug"
    text_content = format_message(title)
  end

  vim.notify(text_content, vim.log.levels.DEBUG, {
    group = nil,
    title = text_title,
    message = text_content,
    timeout = 5000,
    anonymous = false,
    silent = true,
  })
end

return M

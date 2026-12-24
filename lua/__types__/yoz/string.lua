---@meta

---@module 'yoz.string'
---@class yoz.string
local M = {}

---@param text                          string
---@return boolean
function M.is_utf8(text) end

---@param text                          string
---@return integer[]
function M.calc_linewidths(text) end

---@param text                          string
---@param widths                        integer[]|nil
---@return string[]
function M.parse_lines(text, widths) end

return M

---@meta

---@module 'yoz.uri'
---@class yoz.uri
local M = {}

---@param src                           string
---@return string
function M.decode(src) end

---@param src                           string
---@return string
function M.encode(src) end

---@param src                           string
---@return boolean
function M.is_data_uri(src) end

return M

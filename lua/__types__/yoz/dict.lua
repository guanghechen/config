---@meta

---@module 'yoz.dict'
---@class yoz.dict
local dict = {}

---@class yoz.dict.ISearchResult
---@field public type                   'scalar'|'segment'
---@field public indexes                integer[]

---@class yoz.dict.ISearchOptions
---@field public keyword                string
---@field public language               ?string
---@field public max_items              ?integer

---@param options                       yoz.dict.ISearchOptions
---@return yoz.dict.ISearchResult[]
function dict.search(options) end

return dict

---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.dressing.treesitter_context.layout" ---@type string

---The source rows `first` to `last` (0-based, inclusive) that a context node shows.
---@class era.dressing.treesitter_context.IRange
---@field public first                  integer
---@field public last                   integer

---A context range, with the screen row of its first line in the window, which is nil above the topline.
---@class era.dressing.treesitter_context.ICandidate : era.dressing.treesitter_context.IRange
---@field public srow                   ?integer

---@class era.dressing.treesitter_context.layout
local M = {}

---Picks the source rows to show, top to bottom, from candidates ordered outermost first. A candidate joins once its first
---row is hidden: above the topline, or on a screen row the context picked so far covers. Of two on one row the inner
---one stays, and rows beyond `max_height` are cut from the outermost range, which keeps its first lines.
---@param candidates                    era.dressing.treesitter_context.ICandidate[]
---@param max_height                    integer
---@return integer[]
function M.select(candidates, max_height)
  local ranges = {} ---@type era.dressing.treesitter_context.IRange[]
  local height = 0 ---@type integer
  for _, candidate in ipairs(candidates) do
    if candidate.srow == nil or candidate.srow < math.min(max_height, height) then
      local previous = ranges[#ranges] ---@type era.dressing.treesitter_context.IRange|nil
      if previous ~= nil and previous.first == candidate.first then
        height = height - (previous.last - previous.first + 1)
        ranges[#ranges] = nil
      end
      ranges[#ranges + 1] = { first = candidate.first, last = candidate.last }
      height = height + (candidate.last - candidate.first + 1)
    end
  end

  local rows = {} ---@type integer[]
  local excess = height - math.max(max_height, 0) ---@type integer
  for _, range in ipairs(ranges) do
    local size = range.last - range.first + 1 ---@type integer
    if excess >= size then
      excess = excess - size
    else
      for row = range.first, range.last - math.max(excess, 0) do
        rows[#rows + 1] = row
      end
      excess = 0
    end
  end
  return rows
end

return M

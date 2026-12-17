local __module_name__ = "era.dressing.treesitter_context.query" ---@type string

-- A longer context keeps its first lines, as nvim-treesitter-context's multiline_threshold.
local MAX_RANGE_LINES = 20 ---@type integer

---@class era.dressing.treesitter_context.query.ICandidate : era.dressing.treesitter_context.ICandidate
---@field public order                  integer

---@class era.dressing.treesitter_context.query
local M = {}

local queries = {} ---@type table<string, vim.treesitter.Query|false>

-- Node ids are unique only within their tree, and an edit or a parse replaces the tree.
---@type table<TSTree, table<string, era.dressing.treesitter_context.IRange|false>>
local ranges_by_tree = setmetatable({}, { __mode = "k" })

-- Trees with a parse still running. A parse is queued per range, so a new cursor row would start one more coroutine,
-- each taking up to 3 ms of every tick.
---@type table<vim.treesitter.LanguageTree, true>
local parsing = setmetatable({}, { __mode = "k" })

---@param lang                          string
---@return vim.treesitter.Query|nil
local function get_query(lang)
  local query = queries[lang] ---@type vim.treesitter.Query|false|nil
  if query == nil then
    local ok, result = pcall(vim.treesitter.query.get, lang, "context")
    if not ok then
      stl.reporter.error({
        from = __module_name__,
        subject = "get_query",
        message = "Failed to load the context query of " .. lang,
        details = { lang = lang, error = result },
      })
    end
    query = ok and result or false
    queries[lang] = query
  end
  return query or nil
end

-- The lines a context node shows, as nvim-treesitter-context takes them: from its first line to where @context.end
-- starts or @context.final ends, without an end line that has only blanks before the end, trailing blank lines, or
-- lines past the limit.
---@param bufnr                         integer
---@param node                          TSNode
---@param query                         vim.treesitter.Query
---@return era.dressing.treesitter_context.IRange|nil
local function context_range(bufnr, node, query)
  local start_row, start_col = node:start()
  local end_row, end_col = start_row + 1, 0 ---@type integer, integer
  for _, match in query:iter_matches(node, bufnr, 0, -1, { max_start_depth = 0 }) do
    local is_context = false ---@type boolean
    for id, nodes in pairs(match) do
      local capture = nodes[#nodes] ---@type TSNode
      local name = query.captures[id] ---@type string
      if name == "context" then
        is_context = is_context or capture == node
      elseif name == "context.end" then
        end_row, end_col = capture:start()
      elseif name == "context.final" then
        local _, _, final_row, final_col = capture:range()
        end_row, end_col = final_row, final_col
      end
    end

    if is_context then
      if end_row == start_row and end_col == start_col then
        return nil
      end
      local last_row = end_col == 0 and end_row - 1 or end_row ---@type integer
      local lines = vim.api.nvim_buf_get_lines(bufnr, start_row, math.max(start_row, last_row + 1), false) ---@type string[]
      local text_end = end_col == 0 and -1 or end_col ---@type integer
      while #lines > 0 and (#lines > MAX_RANGE_LINES or not lines[#lines]:sub(1, text_end):find("%S")) do
        lines[#lines] = nil
        text_end = -1
      end
      return #lines > 0 and { first = start_row, last = start_row + #lines - 1 } or nil
    end
  end
  return nil
end

---The context ranges around a position, outermost first in document order: those of the named node there and its
---ancestors, in the root tree and each injected tree that holds the position. A parse that cannot finish at once runs
---on, and `on_parse` follows when it completes.
---@param bufnr                         integer
---@param row                           integer
---@param col                           integer
---@param on_parse                      fun(): nil
---@return era.dressing.treesitter_context.query.ICandidate[]
function M.candidates(bufnr, row, col, on_parse)
  local highlighter = vim.treesitter.highlighter.active[bufnr]
  if highlighter == nil then
    return {}
  end

  local range = { row, col, row, col + 1 } ---@type Range4
  local root_tree = highlighter.tree ---@type vim.treesitter.LanguageTree
  if not parsing[root_tree] then
    local running = true ---@type boolean
    local trees = root_tree:parse(range, function(err)
      -- A parse that finishes at once calls back before returning; its trees are used right away.
      if running then
        return
      end
      parsing[root_tree] = nil
      -- The tree runs the callbacks of a range in a loop that also runs those queued meanwhile: a parse of the same
      -- range started from here would call back at once, without end. A timed out parse is not tried again.
      if err == nil then
        vim.schedule(on_parse)
      end
    end)
    running = false
    if trees == nil then
      parsing[root_tree] = true
    end
  end

  local ltrees = { root_tree } ---@type vim.treesitter.LanguageTree[]
  while true do
    local inner = nil ---@type vim.treesitter.LanguageTree|nil
    for _, child in pairs(ltrees[#ltrees]:children()) do
      if child:contains(range) then
        inner = child
        break
      end
    end
    if inner == nil then
      break
    end
    ltrees[#ltrees + 1] = inner
  end

  local candidates = {} ---@type era.dressing.treesitter_context.query.ICandidate[]
  for _, ltree in ipairs(ltrees) do
    local query = get_query(ltree:lang()) ---@type vim.treesitter.Query|nil
    local tree = query and ltree:tree_for_range(range, { ignore_injections = true }) ---@type TSTree|nil
    local root = tree and tree:root() ---@type TSNode|nil
    local node = root and root:named_descendant_for_range(row, col, row, col + 1) ---@type TSNode|nil
    if query and tree and node then
      local ranges = ranges_by_tree[tree] or {} ---@type table<string, era.dressing.treesitter_context.IRange|false>
      ranges_by_tree[tree] = ranges
      local ancestor = root ---@type TSNode|nil
      while ancestor ~= nil do
        local id = ancestor:id() ---@type string
        local context = ranges[id] ---@type era.dressing.treesitter_context.IRange|false|nil
        if context == nil then
          context = context_range(bufnr, ancestor, query) or false
          ranges[id] = context
        end
        if context then
          candidates[#candidates + 1] = { first = context.first, last = context.last, order = #candidates + 1 }
        end
        if ancestor == node then
          break
        end
        ancestor = ancestor:child_with_descendant(node)
      end
    end
  end

  -- An injected tree can start above its host's node, as an HTML element around a code block does.
  table.sort(candidates, function(a, b)
    return a.first < b.first or (a.first == b.first and a.order < b.order)
  end)
  return candidates
end

return M

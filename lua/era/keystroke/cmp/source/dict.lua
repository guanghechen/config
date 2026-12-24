---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.keystroke.cmp.source.dict" ---@type string

local Item = require("era.keystroke.cmp.item")
local M = {}

local ANCHOR_LENGTH = 3 ---@type integer
local MAX_ITEMS = 20 ---@type integer

---Rounds half up; callers pass non-negative values.
---@param value                         number
---@return integer
local function round(value)
  local floor = math.floor(value) ---@type integer
  return value - floor >= 0.5 and floor + 1 or floor
end

---Bounds the words of the sorted dictionary that start with `anchor`.
---@param entries                       { [1]: string, [2]: string }[]
---@param anchor                        string
---@return integer first
---@return integer last                 `first - 1` when no word starts with `anchor`.
local function anchor_range(entries, anchor)
  ---@param inclusive                   boolean Whether the words that start with `anchor` precede the bound.
  ---@return integer
  local function bound(inclusive)
    local low, high = 1, #entries + 1
    while low < high do
      local middle = math.floor((low + high) / 2) ---@type integer
      local prefix = entries[middle][1]:sub(1, ANCHOR_LENGTH) ---@type string
      if prefix < anchor or (inclusive and prefix == anchor) then
        low = middle + 1
      else
        high = middle
      end
    end
    return low
  end
  return bound(false), bound(true) - 1
end

---Adds up the greedy subsequence occurrences of `needle` in `tail`, both lowercase letters; 0 when there is none.
---Each occurrence, matched back from its last letter at the latest positions, scores 30, up to 30 more for its
---longest run of adjacent letters, 50 per letter of each longer run and 120 when it starts the tail, less 15 per
---letter of each gap of two letters or more.
---@param tail                          string
---@param needle                        string
---@return integer
local function subsequence_score(tail, needle)
  local score, next_letter = 0, 1
  for last = 1, #tail do
    if tail:byte(last) == needle:byte(next_letter) then
      if next_letter < #needle then
        next_letter = next_letter + 1
      else
        next_letter = 1
        local positions, position = {}, last ---@type integer[], integer
        for letter = #needle, 1, -1 do
          while tail:byte(position) ~= needle:byte(letter) do
            position = position - 1
          end
          positions[letter] = position
          position = position - 1
        end
        local bonus, longest, run_start = 0, 0, 1
        for letter = 1, #needle do
          if letter == #needle or positions[letter + 1] ~= positions[letter] + 1 then
            local length = letter - run_start + 1 ---@type integer
            longest = math.max(longest, length)
            if length > 1 then
              bonus = bonus + 50 * length
            end
            if run_start == 1 then
              bonus = positions[1] == 1 and bonus + 120 or bonus
            else
              local gap = positions[run_start] - positions[run_start - 1] - 1 ---@type integer
              bonus = gap > 1 and bonus - 15 * gap or bonus
            end
            run_start = letter + 1
          end
        end
        score = score + 30 + round(longest / #needle * 30) + math.max(bonus, 0)
      end
    end
  end
  return score
end

---Indexes of the entries offered for `keyword`. Three letters offer the first words that start with them. A longer
---keyword offers, among the words that start with its first three letters, those whose rest contains the rest of the
---keyword: each literal occurrence counts as a candidate scoring 100 and up to 30 more the later it ends, and without
---one, the subsequence occurrences count as one. When no word matches, the shortest words count, in order.
---@param entries                       { [1]: string, [2]: string }[] Sorted lowercase words and their definitions.
---@param keyword                       string Lowercase ASCII letters, at least three.
---@return integer[]
local function search(entries, keyword)
  local first, last = anchor_range(entries, keyword:sub(1, ANCHOR_LENGTH))
  local indexes = {} ---@type integer[]
  if #keyword == ANCHOR_LENGTH then
    for index = first, math.min(last, first + MAX_ITEMS - 1) do
      indexes[#indexes + 1] = index
    end
    return indexes
  end
  local needle = keyword:sub(ANCHOR_LENGTH + 1) ---@type string
  local candidates = {} ---@type { [1]: integer, [2]: integer }[] Score and entry index.
  for index = first, last do
    local tail = entries[index][1]:sub(ANCHOR_LENGTH + 1) ---@type string
    local init, matched = 1, false
    while true do
      local _, finish = tail:find(needle, init, true)
      if finish == nil then
        break
      end
      candidates[#candidates + 1] = { 100 + round(finish / #tail * 30), index }
      init, matched = finish + 1, true
    end
    local score = matched and 0 or subsequence_score(tail, needle) ---@type integer
    if score > 0 then
      candidates[#candidates + 1] = { score, index }
    end
  end
  if #candidates == 0 then
    for index = first, last do
      candidates[#candidates + 1] = { -#entries[index][1], index }
    end
  end
  table.sort(candidates, function(a, b)
    return a[1] > b[1] or (a[1] == b[1] and a[2] < b[2])
  end)
  -- A word with several literal occurrences can take several of the slots; adjacent ones offer it once.
  for position = 1, math.min(#candidates, MAX_ITEMS) do
    local index = candidates[position][2] ---@type integer
    if index ~= indexes[#indexes] then
      indexes[#indexes + 1] = index
    end
  end
  return indexes
end

---@param context                       era.keystroke.cmp.IContext
---@param callback                      fun(response: era.keystroke.cmp.IResponse): nil
---@return nil
function M.complete(context, callback)
  local keyword = context.keyword
  if #keyword < ANCHOR_LENGTH or not keyword:match("^[A-Za-z]+$") then
    callback({ items = {}, incomplete = true })
    return
  end
  local entries = stl.dict.en
  local items = {} ---@type era.keystroke.cmp.IItem[]
  for _, index in ipairs(search(entries, keyword:lower())) do
    local entry = entries[index]
    local word = entry[1]
    if keyword:match("^%u%u") then
      word = word:upper()
    elseif keyword:match("^%u") then
      word = word:sub(1, 1):upper() .. word:sub(2)
    end
    items[#items + 1] = Item.new(context, "dict", {
      label = word,
      filterText = entry[1],
      kind = vim.lsp.protocol.CompletionItemKind.Text,
      textEdit = Item.text_edit(context, context.start_col, word),
      documentation = { kind = "plaintext", value = entry[2] },
    })
  end
  -- The dictionary caps results, so a longer prefix can expose previously omitted words.
  callback({ items = items, incomplete = true })
end

return M

local harness = require("__test__.support.harness")
local runtime = require("__test__.specs.era.keystroke.cmp._support.runtime")
runtime.setup()
local t = harness.new()
local Dict = require("era.keystroke.cmp.source.dict")

---@param words                         string[]
---@return nil
local function use_dictionary(words)
  local entries = {} ---@type { [1]: string, [2]: string }[]
  for index, word in ipairs(words) do
    entries[index] = { word, "definition of " .. word }
  end
  t:patch_table(stl.dict, "en", entries)
end

---@param line                          string
---@return era.keystroke.cmp.IResponse
local function complete(line)
  local response ---@type era.keystroke.cmp.IResponse|nil
  Dict.complete(runtime.context(line), function(value)
    response = value
  end)
  return assert(response, "the dictionary answers within complete()")
end

---@param line                          string
---@return string[]
local function labels(line)
  local response = complete(line)
  t.assert_true(response.incomplete, line .. " stays incomplete")
  return vim.tbl_map(function(item)
    return item.raw.label
  end, response.items)
end

t:test(
  "every three-letter start in the English dictionary offers its first twenty words in dictionary order",
  function()
    local entries = require("stl.dict.en")
    t:patch_table(stl.dict, "en", entries)
    local anchors, words = {}, {} ---@type string[], table<string, string[]>
    for _, entry in ipairs(entries) do
      local anchor = entry[1]:sub(1, 3)
      if words[anchor] == nil then
        anchors[#anchors + 1], words[anchor] = anchor, {}
      end
      if #words[anchor] < 20 then
        table.insert(words[anchor], entry[1])
      end
    end
    t.assert_true(#anchors > 0, "the dictionary has words")
    for _, anchor in ipairs(anchors) do
      t.assert_same(words[anchor], labels(anchor), anchor)
    end
  end
)

t:test("keywords other than three or more ASCII letters offer nothing", function()
  use_dictionary({ "abandon", "abcde", "señor" })
  for _, line in ipairs({ "", "ab", "abc1", "ab_cd", "señ" }) do
    t.assert_same({}, labels(line), line)
  end
end)

t:test("three letters offer the first twenty words that start with them, in dictionary order", function()
  local words, expected = { "comb" }, {}
  for code = ("a"):byte(), ("y"):byte() do
    words[#words + 1] = "con" .. string.char(code) .. "x"
    if #expected < 20 then
      expected[#expected + 1] = words[#words]
    end
  end
  words[#words + 1] = "cook"
  use_dictionary(words)
  t.assert_same(expected, labels("con"))
  t.assert_same({ "cook" }, labels("coo"))
  t.assert_same({}, labels("cop"))
end)

t:test("longer keywords offer the words of their first three letters whose rest holds the keyword's rest", function()
  use_dictionary({ "comet", "compass", "competitor", "comptroller", "computer", "condor" })
  -- A subsequence that starts the rest without long gaps outranks the literal "ptr" in "comptroller".
  t.assert_same({ "computer", "competitor", "comptroller" }, labels("comptr"))
  t.assert_same({ "comptroller" }, labels("comptro"))
  t.assert_same({ "compass" }, labels("compas"))
end)

t:test("subsequence letters that run together outrank a scattered subsequence that starts the rest", function()
  use_dictionary({ "abcdxxxfxe", "abcxdfxe" })
  t.assert_same({ "abcxdfxe", "abcdxxxfxe" }, labels("abcdfe"))
end)

t:test(
  "a literal occurrence ranks higher the nearer it ends to the end of the rest, ties in dictionary order",
  function()
    use_dictionary({ "walnut", "walnuts", "walrus" })
    t.assert_same({ "walnut", "walnuts" }, labels("walnu"))
    t.assert_same({ "walnut", "walrus", "walnuts" }, labels("walu"))
  end
)

t:test("adjacent candidates of the same word offer it once", function()
  use_dictionary({ "fascinating", "fashion" })
  t.assert_same({ "fascinating", "fashion" }, labels("fasin"))
end)

t:test("a keyword nothing matches offers the shortest words that start with its first three letters", function()
  use_dictionary({ "walkabout", "wall", "wallet", "walt", "warm" })
  t.assert_same({ "wall", "walt", "wallet", "walkabout" }, labels("walx"))
end)

t:test("longer keywords offer at most twenty words", function()
  local words = {}
  for code = ("a"):byte(), ("y"):byte() do
    words[#words + 1] = "con" .. string.char(code) .. "x"
  end
  use_dictionary(words)
  t.assert_same(vim.list_slice(words, 1, 20), labels("conx"))
end)

t:test("the keyword case shapes the inserted word while the item filters and documents the dictionary entry", function()
  use_dictionary({ "walnut" })
  for line, word in pairs({
    ["a walnu"] = "walnut",
    ["a Walnu"] = "Walnut",
    ["a WAlnu"] = "WALNUT",
    ["a WALNU"] = "WALNUT",
  }) do
    local context = runtime.context(line)
    local response = complete(line)
    t.assert_eq(1, #response.items, line)
    local item = response.items[1]
    t.assert_eq("dict", item.source, line)
    t.assert_eq(context.start_col, item.start_col, line)
    t.assert_same({
      label = word,
      filterText = "walnut",
      kind = vim.lsp.protocol.CompletionItemKind.Text,
      textEdit = {
        newText = word,
        range = {
          start = { line = context.row, character = context.start_col },
          ["end"] = { line = context.row, character = context.col },
        },
      },
      documentation = { kind = "plaintext", value = "definition of walnut" },
    }, item.raw, line)
  end
end)

t:run()

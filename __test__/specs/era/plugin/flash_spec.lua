local bootstrap = require("__test__.support.bootstrap")
local harness = require("__test__.support.harness")

local t = harness.new()

bootstrap.with_global(t, "stl", {
  filetype = {
    get_no_flash_filetypes = function()
      return {}
    end,
  },
})

local spec = require("era.plugin.flash")

t:test("flash is loaded only by its proxy keys", function()
  t.assert_nil(spec.event, "eager event")
  t.assert_true(type(spec.keys) == "table" and #spec.keys > 0, "proxy keys")

  local search_keys = { ["/"] = false, ["?"] = false }
  for _, key in ipairs(spec.keys) do
    if search_keys[key.lhs] ~= nil then
      t.assert_nil(key.rhs, "native search replay for " .. key.lhs)
      search_keys[key.lhs] = true
    else
      t.assert_true(type(key.rhs) == "function", "proxy callback for " .. key.lhs)
    end
  end
  t.assert_true(search_keys["/"], "forward search proxy")
  t.assert_true(search_keys["?"], "backward search proxy")
end)

t:test("flash searches no non-focusable window, such as a treesitter context float", function()
  local bufnr = t:buffer({ "text" })
  local float = t:window(bufnr, { relative = "editor", row = 0, col = 0, width = 10, height = 1, focusable = false })
  local excluded = function(winnr)
    for _, exclude in ipairs(spec.opts.search.exclude) do
      if type(exclude) == "function" and exclude(winnr) then
        return true
      end
    end
    return false
  end

  t.assert_true(excluded(float), "non-focusable float")
  t.assert_false(excluded(vim.api.nvim_get_current_win()), "split")
end)

t:run()

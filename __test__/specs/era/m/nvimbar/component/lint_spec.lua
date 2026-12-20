local harness = require("__test__.support.harness")
require("ark.bootstrap").setup()

local t = harness.new()

t:test("switching a linter off clears its diagnostics, and switching it on lints the buffer again", function()
  local open_selector = nil ---@type function|nil
  t:patch_table(dot.G, "register_anonymous_fn", function(fn)
    open_selector = fn
    return "__test_lint_selector"
  end)
  local namespaces = { cspell = 41 } ---@type table<string, integer>
  t:patch_table(package.loaded, "lint", {
    linters_by_ft = {},
    _resolve_linter_by_ft = function()
      return { "cspell" }
    end,
    get_namespace = function(name)
      return namespaces[name]
    end,
  })
  t:patch_table(vim.ui, "select", function(items, _, on_choice)
    on_choice(items[1])
  end)
  local resets = {} ---@type integer[]
  t:patch_table(vim.diagnostic, "reset", function(namespace)
    resets[#resets + 1] = namespace
  end)
  local scheduled = {} ---@type integer[]
  t:patch_table(dot.state.status.lint_schedule_nr, "next", function(_, bufnr)
    scheduled[#scheduled + 1] = bufnr
  end)
  local Lint = assert(loadfile("lua/era/m/nvimbar/component/lint.lua"))()

  assert(open_selector, "selector")()
  t.assert_false(Lint.is_linter_enabled("cspell"), "switched off")
  t.assert_same({ 41 }, resets, "diagnostics cleared")
  t.assert_same({}, scheduled, "no lint while off")

  open_selector()
  t.assert_true(Lint.is_linter_enabled("cspell"), "switched on")
  t.assert_same({ 41 }, resets, "nothing more cleared")
  t.assert_same({ vim.api.nvim_get_current_buf() }, scheduled, "current buffer linted")
end)

t:run()

local harness = require("__test__.support.harness")
local t = harness.new()

t:test("server configs leave the shared capabilities and attach logic to era.m.lsp.event", function()
  local names = {} ---@type string[]
  for name, kind in vim.fs.dir("lsp") do
    if kind == "file" and vim.endswith(name, ".lua") then names[#names + 1] = name end
  end
  table.sort(names)
  t.assert_true(#names > 0, "server configs")

  for _, name in ipairs(names) do
    local source = table.concat(vim.fn.readfile("lsp/" .. name), "\n")
    -- LspAttach runs the shared on_attach before a config's own; wiring it in again would count the client twice.
    -- Configs reach the event module only to bind their own keymaps.
    for member in source:gmatch("era%.m%.lsp%.event%.([%w_]+)") do
      t.assert_eq("bindkeys", member, name .. " uses era.m.lsp.event")
    end
    t.assert_nil(source:find("era%.m%.lsp%.event%f[^%w_.]"), name .. " aliases era.m.lsp.event")
    t.assert_nil(source:find("require%([\"']era%.m%.lsp%.event[\"']%)"), name .. " requires era.m.lsp.event")
    -- A whole copy of the client capabilities would replace the lists and settings of the shared `*` config.
    t.assert_nil(source:find("make_client_capabilities", 1, true), name .. " copies the client capabilities")
  end
end)

t:run()

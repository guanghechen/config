local t = require("__test__.support.harness").new()

---@return __test__.support.UI, string
local function editor()
  local marker = t:tempdir() .. "/marker"
  local ui = require("__test__.support.ui").open(t, { width = 80, height = 24 })
  ui:lua(
    [=[
    local marker = ...
    stl = { nvim = { fn = require("stl.nvim.fn") }, reporter = { warn = function() end } }
    pending, prompts, cancellations, choice, stuck = true, 0, 0, 1, false
    vim.ui.input = function(options, done)
      assert(options.inputtype == "confirmation")
      prompts = prompts + 1
      done(choice == 2 and "y" or "")
    end
    require("era.m.filetree.exit").setup({
      pending = function() return pending end,
      poll = function() end,
      cancel_all = function()
        cancellations = cancellations + 1
        vim.defer_fn(function() pending = stuck end, 100)
      end,
    })
    vim.api.nvim_create_autocmd("VimLeavePre", { callback = function()
      vim.fn.writefile({ pending and "unsafe" or "stopped", tostring(cancellations) }, marker)
    end })
  ]=],
    marker
  )
  return ui, marker
end

t:test("Wait cancels the actual typed quit without replacing windows or cancelling tasks", function()
  local ui = editor()
  local winnr = ui:rpc("nvim_get_current_win")
  ui:rpc("nvim_input", ":qall!\r")
  ui:wait_lua("return prompts == 1", 5000)
  t.assert_eq(winnr, ui:rpc("nvim_get_current_win"))
  t.assert_eq(0, ui:lua("return cancellations"))
  t.assert_true(ui:lua("return pending"))
end)

t:test("closing one pane does not request process exit confirmation", function()
  local ui = editor()
  ui:rpc("nvim_command", "vnew")
  ui:rpc("nvim_input", ":q\r")
  ui:wait_until(function()
    return #ui:rpc("nvim_list_wins") == 1
  end, 5000)
  t.assert_eq(0, ui:lua("return prompts"))
  t.assert_eq(0, ui:lua("return cancellations"))
end)

t:test("quit chains distinguish closing a pane from exiting the process", function()
  local ui = editor()
  ui:rpc("nvim_command", "vnew")
  ui:rpc("nvim_input", ":q | qall!\r")
  ui:wait_lua("return prompts == 1", 5000)
  t.assert_eq(2, #ui:rpc("nvim_list_wins"))
  t.assert_eq(0, ui:lua("return cancellations"))
  ui:rpc("nvim_input", ":echo 1 | q\r")
  ui:wait_until(function()
    return #ui:rpc("nvim_list_wins") == 1
  end, 5000)
  t.assert_eq(1, ui:lua("return prompts"))
  ui:rpc("nvim_input", ":split | q\r")
  ui:wait_until(function()
    return ui:rpc("nvim_get_mode").mode == "n"
  end, 5000)
  t.assert_eq(1, #ui:rpc("nvim_list_wins"))
  t.assert_eq(1, ui:lua("return prompts"))
end)

t:test("only and tab commands in a quit chain preserve the default Wait choice", function()
  for _, case in ipairs({
    { setup = "vnew", command = "only | q" },
    { setup = "vnew", command = "wincmd o | q" },
    { setup = "tabnew", command = "tabonly | q" },
    { setup = "tabnew", command = "tabclose | q" },
    { setup = "tabnew | vnew", command = "only | tabonly | q" },
  }) do
    local ui = editor()
    ui:rpc("nvim_command", case.setup)
    local windows = #ui:rpc("nvim_list_wins")
    ui:rpc("nvim_input", ":" .. case.command .. "\r")
    ui:wait_lua("return prompts == 1", 5000)
    t.assert_eq(windows, #ui:rpc("nvim_list_wins"), case.command)
    t.assert_eq(0, ui:lua("return cancellations"))
  end
end)

t:test("confirmed exit and direct scripted exit both wait for cancellation acknowledgement", function()
  for _, scripted in ipairs({ false, true }) do
    local ui, marker = editor()
    if scripted then
      pcall(ui.rpc, ui, "nvim_command", "qall!")
    else
      ui:lua("choice = 2")
      ui:rpc("nvim_input", ":qall!\r")
    end
    t.wait_until(function()
      return ui.exit_code ~= nil
    end, 5000)
    t.assert_eq("stopped", vim.fn.readfile(marker)[1])
    t.assert_eq("1", vim.fn.readfile(marker)[2])
  end
end)

t:test("direct scripted exit stops waiting once cancellation outlasts the limit", function()
  local ui, marker = editor()
  -- A hung external tool never reaches its native terminal state; each reading of the clock advances it by a second.
  ui:lua([[
    stuck = true
    local hrtime, offset = vim.uv.hrtime, 0
    vim.uv.hrtime = function()
      offset = offset + 1000000000
      return hrtime() + offset
    end
  ]])
  pcall(ui.rpc, ui, "nvim_command", "qall!")
  t.wait_until(function()
    return ui.exit_code ~= nil
  end, 5000)
  t.assert_eq("unsafe", vim.fn.readfile(marker)[1], "exited while IO was still stopping")
  t.assert_eq("1", vim.fn.readfile(marker)[2])
end)

t:run()

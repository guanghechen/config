require("ark.bootstrap").setup()
local t = require("__test__.support.harness").new()

local S = era.m.notepad

---A view over a fresh workspace store in a new directory; the case closes both.
---@return era.m.notepad.View
local function open_view()
  local dirpath = t:tempdir()
  local locate = dot.path.locate_workspace_filepath
  t:patch_table(dot.path, "locate_workspace_filepath", function(filename)
    return filename == "notepad" and dirpath or locate(filename)
  end)
  t:patch_table(package.loaded, "era.m.notepad.store", nil)
  local view = S.View.new()
  local store = S.Store.workspace()
  t:defer(function()
    -- The buffer outlives a disposed view under its fixed name, which the next view takes.
    local bufnr = view:get_bufnr()
    view:hide()
    view:dispose()
    if bufnr ~= nil then
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end
    store._flush_debounced:cancel()
    store._state = nil
  end)
  return view
end

t:test("switching, history, removal and renaming reach the buffer and the winbar", function()
  local view = open_view()
  local first = assert(view:current_item())
  t.assert_true(view:rename(first.uuid, "Alpha"))
  view:set_content(first.uuid, "first")
  local second = view:create("Second")
  view:set_content(second.uuid, "second")
  view:show()

  local winbar = "" ---@type string
  ---Waits until the buffer shows `content` under a winbar redrawn since the previous step, which names `present` and not
  ---`absent`; the winbar always changes between these steps, as the mark of the active note moves.
  ---@param content                     string
  ---@param present                     string
  ---@param absent                      ?string
  ---@return nil
  local function shows(content, present, absent)
    t.wait_until(function()
      local bufnr, winnr = view:get_bufnr(), view:get_winnr()
      if bufnr == nil or winnr == nil then
        return false
      end
      local bar = vim.api.nvim_get_option_value("winbar", { win = winnr })
      return table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n") == content
        and bar ~= winbar
        and bar:find(present, 1, true) ~= nil
        and (absent == nil or bar:find(absent, 1, true) == nil)
    end, 5000, string.format("the view shows %q under a redrawn winbar with %q", content, present))
    winbar = vim.api.nvim_get_option_value("winbar", { win = assert(view:get_winnr()) })
  end

  shows("second", "Second")
  t.assert_true(view:focus_uuid(first.uuid))
  shows("first", "Alpha")
  t.assert_true(view:go_backward())
  shows("second", "Second")
  t.assert_true(view:go_forward())
  shows("first", "Alpha")
  t.assert_true(view:remove(first.uuid), "the active note is removed")
  shows("second", "Second", "Alpha")
  t.assert_true(view:rename(second.uuid, "Renamed"))
  shows("second", "Renamed", "Second")
end)

t:test("a split shows the notes on the given side without touching the global split options", function()
  local view = open_view()
  -- Options are set through `vim.o`, whose writes a raw table patch would not reach.
  local splitright, splitbelow = vim.o.splitright, vim.o.splitbelow
  t:defer(function()
    vim.o.splitright, vim.o.splitbelow = splitright, splitbelow
  end)
  local origin = vim.api.nvim_get_current_win()
  local position = vim.api.nvim_win_get_position(origin)
  for _, global in ipairs({ false, true }) do
    vim.o.splitright, vim.o.splitbelow = global, global
    for _, case in ipairs({
      { "h", 2, -1 },
      { "l", 2, 1 },
      { "k", 1, -1 },
      { "j", 1, 1 },
    }) do
      local direction, axis, sign = case[1], case[2], case[3]
      local name = string.format("%s with the global split options %s", direction, tostring(global))
      vim.api.nvim_set_current_win(origin)
      view:split(direction)
      local winnr = vim.api.nvim_get_current_win()
      t:defer(function()
        if vim.api.nvim_win_is_valid(winnr) then
          vim.api.nvim_win_close(winnr, true)
        end
      end)
      t.assert_true(winnr ~= origin, name .. " opens a window")
      t.assert_eq(view:get_bufnr(), vim.api.nvim_win_get_buf(winnr), name .. " shows the notes")
      local offset = vim.api.nvim_win_get_position(winnr)[axis] - vim.api.nvim_win_get_position(origin)[axis]
      t.assert_true(offset * sign > 0, name .. " opens on its side")
      t.assert_true(vim.api.nvim_get_option_value("number", { win = winnr }), name .. " takes the note options")
      t.assert_true(vim.api.nvim_get_option_value("winfixbuf", { win = winnr }), name .. " keeps the notes")
      vim.api.nvim_win_close(winnr, true)
      t.assert_same(position, vim.api.nvim_win_get_position(origin))
      t.assert_eq(global, vim.api.nvim_get_option_value("splitright", {}), name .. " leaves splitright")
      t.assert_eq(global, vim.api.nvim_get_option_value("splitbelow", {}), name .. " leaves splitbelow")
    end
  end
end)

t:run()

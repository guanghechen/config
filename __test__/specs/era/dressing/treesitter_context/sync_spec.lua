local Grid = require("__test__.support.ui_grid")
local UI = require("__test__.support.ui")
local t = require("__test__.support.harness").new()

---@class era.dressing.treesitter_context.test.IFrameRow
---@field lnum                          integer|nil
---@field context                       boolean

-- A child Nvim with the full runtime, recording for each flush the line number shown on the top rows of the window and
-- whether each row is a context row, told apart by the background of the context gutter. The buffer holds a function from
-- row 1 to 201 with an `if` from row 120 to 200, unless `lines` returns others. `prepare` runs once they are in;
-- `setup` replaces starting the Lua highlighter, before this module starts; `after` runs on the next tick.
---@param options                       ?{ prepare?: string, setup?: string, after?: string, lines?: string }
---@return __test__.support.UI ui
---@return { frames: era.dressing.treesitter_context.test.IFrameRow[][] } recorder
local function start(options)
  options = options or {}
  local ui = UI.open(t)
  local recorder = { frames = {}, top = 0 }
  Grid.new(ui, function(model)
    local frame = {} ---@type era.dressing.treesitter_context.test.IFrameRow[]
    for row = recorder.top, recorder.top + 5 do
      local cells = model.grids[1].rows[row + 1] ---@type table[]
      local text = {} ---@type string[]
      for col = 1, 8 do
        text[col] = cells[col][1]
      end
      -- The first column belongs to the gutter, whose context rows take the context background too.
      local highlight = model.highlights[cells[1][2]] or {} ---@type table
      frame[#frame + 1] =
        { lnum = tonumber(table.concat(text):match("%d+")), context = highlight.background == 0x202020 }
    end
    recorder.frames[#recorder.frames + 1] = frame
  end)
  ui:start({ width = 80, height = 42, runtime = "ark" })
  ui:lua(
    [=[
    local options = ...
    vim.o.number = true
    vim.o.relativenumber = false
    -- Eligible windows show the configuration's global statuscolumn; this one shows the line numbers alone.
    vim.o.statuscolumn = "%l "
    vim.o.signcolumn = "no"
    vim.o.scrolloff = 0
    vim.o.list = false
    vim.api.nvim_set_hl(0, "TreesitterContext", { bg = "#202020" })
    vim.api.nvim_set_hl(0, "TreesitterContextBottom", { bg = "#202020" })
    vim.api.nvim_set_hl(0, "TreesitterContextLineNumber", { bg = "#202020" })
    function shown_floats()
      local count = 0
      for _, winnr in ipairs(vim.api.nvim_list_wins()) do
        if vim.w[winnr].wintype == "ux:treesitter-context" and not vim.api.nvim_win_get_config(winnr).hide then
          count = count + 1
        end
      end
      return count
    end
    local lines
    if options.lines then
      lines = assert(loadstring(options.lines))()
    else
      lines = { "function f()" }
      for i = 2, 119 do
        lines[#lines + 1] = ("  print(%d)"):format(i)
      end
      lines[#lines + 1] = "  if x then"
      for i = 121, 199 do
        lines[#lines + 1] = ("    print(%d)"):format(i)
      end
      vim.list_extend(lines, { "  end", "end" })
    end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    -- The toggle defaults to on only in a Git repository; these cases need it on wherever the checkout is.
    dot.context.plugin.treesitter_context:next(true)
    if options.prepare then
      assert(loadstring(options.prepare))()
    end
    if options.setup then
      assert(loadstring(options.setup))()
    else
      vim.bo.filetype = "lua"
      vim.treesitter.start(0, "lua")
    end
    require("era.dressing.treesitter_context").dressing()
    if options.after then
      vim.schedule(function()
        assert(loadstring(options.after))()
      end)
    end
  ]=],
    { prepare = options.prepare, setup = options.setup, after = options.after, lines = options.lines }
  )
  recorder.top =
    ui:lua("local info = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1]; return info.winrow - 1 + info.winbar")
  return ui, recorder
end

---@param ui                            __test__.support.UI
---@param topline                       integer
---@param lnum                          integer
---@return nil
local function view(ui, topline, lnum)
  ui:lua("local topline, lnum = ...; vim.fn.winrestview({ topline = topline, lnum = lnum, col = 4 })", topline, lnum)
  ui:rpc("nvim_input", "<Ignore>")
end

-- The context rows at the top of a frame, and the line number on the first row below them.
---@param frame                         era.dressing.treesitter_context.test.IFrameRow[]
---@return integer[] headers
---@return integer|nil below
local function split(frame)
  local headers = {} ---@type integer[]
  local at = 1 ---@type integer
  while frame[at] and frame[at].context do
    headers[#headers + 1] = frame[at].lnum
    at = at + 1
  end
  return headers, frame[at] and frame[at].lnum
end

-- The context rows of the cursor on row 150, in the `if` that starts on row 120, for a frame whose rows under the
-- context start at `below`.
---@param headers                       integer[]
---@param below                         integer
---@return integer[]
local function expected_at_150(headers, below)
  local topline = below - #headers ---@type integer
  return topline >= 120 and { 1, 120 } or { 1 }
end

---@param recorder                      table
---@param predicate                     fun(headers: integer[], below: integer|nil): boolean
---@return boolean
local function last_frame(recorder, predicate)
  local frame = recorder.frames[#recorder.frames] ---@type era.dressing.treesitter_context.test.IFrameRow[]|nil
  if frame == nil then
    return false
  end
  return predicate(split(frame))
end

t:test("every frame of a scroll shows the context of the rows it shows", function()
  local ui, recorder = start()
  view(ui, 112, 150)
  ui:wait_until(function()
    return last_frame(recorder, function(headers)
      return headers[1] == 1
    end)
  end, 5000, "context shows")
  local first = #recorder.frames + 1 ---@type integer
  for _ = 1, 20 do
    ui:rpc("nvim_input", "<C-e>")
  end
  ui:wait_until(function()
    return ui:lua("return vim.fn.line('w0')") == 132
  end, 5000, "scrolled")
  vim.wait(200)

  local crossed = false ---@type boolean
  for index = first, #recorder.frames do
    local headers, below = split(recorder.frames[index])
    t.assert_same(expected_at_150(headers, assert(below)), headers, "frame " .. index)
    crossed = crossed or #headers == 2
  end
  t.assert_true(crossed, "the scroll passes the if row")
end)

t:test("every frame of a view a later handler restores in the same event shows its own context", function()
  local ui, recorder = start()
  view(ui, 132, 150)
  ui:wait_until(function()
    return last_frame(recorder, function(headers)
      return #headers == 2
    end)
  end, 5000, "context shows")
  -- Registered after this module's handlers, so it runs after them, as the scroll animation's restore can.
  ui:lua([[
    local armed = true
    vim.api.nvim_create_autocmd("WinScrolled", {
      callback = function()
        if armed then
          armed = false
          vim.fn.winrestview({ topline = 112, lnum = 150, col = 4 })
        end
      end,
    })
  ]])
  local first = #recorder.frames + 1 ---@type integer
  ui:rpc("nvim_input", "<C-e>")
  -- No requests meanwhile: one runs the child's main loop, whose next WinScrolled would correct a stale frame. The
  -- frames come in on their own, so the wait reads them alone.
  vim.wait(500)
  t.wait_until(function()
    return last_frame(recorder, function(headers, below)
      return below == 113 and #headers == 1
    end)
  end, 5000, "the restored view")

  for index = first, #recorder.frames do
    local headers, below = split(recorder.frames[index])
    t.assert_same(expected_at_150(headers, assert(below)), headers, "frame " .. index)
  end
end)

t:test("the first frame of an animated search jump in a mapping shows its own context", function()
  local ui, recorder = start({
    -- This module's handlers come first, before those of the scroll animation, which restores its start view in its
    -- SafeState handler once the keys of a mapping have run.
    after = [[
      require("era.dressing.scroll").dressing()
      vim.keymap.set("n", "n", "nzzzv")
      vim.fn.setreg("/", "print(180)")
      vim.v.searchforward = 1
    ]],
  })
  view(ui, 112, 150)
  ui:wait_until(function()
    return last_frame(recorder, function(headers)
      return headers[1] == 1
    end)
  end, 5000, "context shows")
  local first = #recorder.frames + 1 ---@type integer
  ui:rpc("nvim_input", "n")
  ui:wait_until(function()
    return ui:lua("return vim.fn.line('.')") == 180 and #recorder.frames > first + 3
  end, 5000, "the jump animates")
  vim.wait(400)

  for index = first, #recorder.frames do
    local headers, below = split(recorder.frames[index])
    for _, lnum in ipairs(headers) do
      t.assert_true(below ~= nil and lnum < below, ("frame %d: context row %d over row %s"):format(index, lnum, below))
    end
  end
end)

t:test("a jump into a nested scope shows its context from the first frame", function()
  local ui, recorder = start()
  view(ui, 1, 1)
  vim.wait(200)
  local first = #recorder.frames + 1 ---@type integer
  ui:rpc("nvim_input", "150gg")
  ui:wait_until(function()
    return ui:lua("return vim.fn.line('.')") == 150 and #recorder.frames >= first
  end, 5000, "jumped")
  vim.wait(200)

  local topline = ui:lua("return vim.fn.line('w0')") ---@type integer
  local expected = topline >= 120 and { 1, 120 } or { 1 } ---@type integer[]
  -- Typing the count redraws the command area before the jump moves the view.
  local jumped = nil ---@type integer|nil
  for index = first, #recorder.frames do
    local _, below = split(recorder.frames[index])
    if below ~= nil and below > 100 then
      jumped = index
      break
    end
  end
  t.assert_true(jumped ~= nil, "a frame shows the jump")
  t.assert_same(expected, (split(recorder.frames[jumped])), "first frame after the jump")
  t.assert_same(expected, (split(recorder.frames[#recorder.frames])), "last frame")
end)

t:test("turning wrap off keeps the context off the cursor row", function()
  local ui = start({
    lines = [[
      local lines = { "function f()", "  if x then", "    for i = 1, 3 do" }
      for i = 4, 60 do
        lines[#lines + 1] = "      print('" .. string.rep("w", 180) .. "')"
      end
      vim.list_extend(lines, { "    end", "  end", "end" })
      return lines
    ]],
    prepare = "vim.wo.wrap = true",
  })
  -- Rows 6 and 7 wrap to three screen lines each, so the cursor on row 8 sits six rows down, under three context rows.
  view(ui, 6, 8)
  ui:wait_until(function()
    return ui:lua("return shown_floats()") == 4
  end, 5000, "three context rows and the gutter")

  ui:lua("vim.wo.wrap = false")
  ui:rpc("nvim_input", "<Ignore>")
  -- Now the cursor is on the third row: two context rows fit above it.
  ui:wait_until(function()
    return ui:lua("return shown_floats()") == 3
  end, 5000, "two context rows and the gutter")
end)

t:test("a topline smoothscroll scrolled past its first character takes no room and raises nothing", function()
  local ui, recorder = start({
    lines = [[
      local lines = { "function f()", "  if x then", "    print('" .. string.rep("w", 300) .. "')" }
      for i = 4, 60 do
        lines[#lines + 1] = ("    print(%d)"):format(i)
      end
      vim.list_extend(lines, { "  end", "end" })
      return lines
    ]],
    prepare = [[
      vim.wo.wrap = true
      vim.wo.smoothscroll = true
      reports = {}
      stl.reporter.error = function(report)
        reports[#reports + 1] = report
      end
    ]],
  })
  -- The cursor on the long row 3, the topline, whose first screen line is scrolled away.
  ui:lua("vim.fn.winrestview({ topline = 3, skipcol = 76, lnum = 3, col = 250 })")
  ui:rpc("nvim_input", "<Ignore>")
  vim.wait(300)
  t.assert_eq(76, ui:lua("return vim.fn.winsaveview().skipcol"), "skipcol")
  t.assert_same({}, (split(recorder.frames[#recorder.frames])), "no room on the topline")

  -- Below that topline, the function and the if above it show.
  ui:lua("vim.fn.winrestview({ topline = 3, skipcol = 76, lnum = 8, col = 4 })")
  ui:rpc("nvim_input", "<Ignore>")
  ui:wait_until(function()
    return last_frame(recorder, function(headers)
      return #headers == 2
    end)
  end, 5000, "function and if")
  t.assert_same({}, ui:lua("return reports"), "reports")
end)

t:test("a parse that finishes later brings the context without another key", function()
  local ui, recorder = start({
    lines = [[
      local lines = { "function f()", "  if x then" }
      for i = 3, 20000 do
        lines[#lines + 1] = ("    local v%d = %d"):format(i, i)
      end
      vim.list_extend(lines, { "  end", "end" })
      return lines
    ]],
  })
  -- Far more than the 3 ms a parse runs before it yields: the first parse cannot finish at once.
  view(ui, 10000, 10010)
  ui:wait_until(function()
    return last_frame(recorder, function(headers)
      return #headers == 2
    end)
  end, 10000, "the context once the parse completes")
end)

t:test("a highlighter started after this module's FileType handler gets the context", function()
  local ui, recorder = start({
    setup = [[
      vim.api.nvim_create_autocmd("FileType", {
        pattern = "lua",
        callback = function(event)
          vim.treesitter.start(event.buf, "lua")
        end,
      })
    ]],
    after = [[
      vim.fn.winrestview({ topline = 132, lnum = 150, col = 4 })
      vim.bo.filetype = "lua"
    ]],
  })
  ui:wait_until(function()
    return last_frame(recorder, function(headers)
      return #headers == 2
    end)
  end, 5000, "the context without another key")
end)

t:test("a new line in Insert mode updates the context", function()
  local ui, recorder = start()
  -- The cursor on the top row leaves no room for a context.
  view(ui, 125, 125)
  vim.wait(200)
  t.assert_same({}, (split(recorder.frames[#recorder.frames])), "no room")

  ui:rpc("nvim_input", "A<CR>")
  ui:wait_until(function()
    return last_frame(recorder, function(headers)
      return headers[1] == 120
    end)
  end, 5000, "the innermost context shows in the room the new line makes")
  ui:rpc("nvim_input", "<Esc>")
end)

t:test("a click on a context row lands on its row though the release comes amid the scroll it starts", function()
  local ui, recorder = start({ after = [[require("era.dressing.scroll").dressing()]] })
  view(ui, 130, 150)
  ui:wait_until(function()
    return last_frame(recorder, function(headers)
      return headers[1] == 1 and headers[2] == 120
    end)
  end, 5000, "context shows")

  -- A hand lets go of the button about a tenth of a second after pressing it, while the jump to row 1 still
  -- scrolls; the release goes in on the first frame between the start view and the target.
  ui:lua(
    [[
    local row, col = ...
    released = false
    local timer = assert(vim.uv.new_timer())
    timer:start(5, 5, vim.schedule_wrap(function()
      local topline = vim.fn.line("w0")
      if not released and topline > 1 and topline < 130 then
        released = true
        timer:stop()
        timer:close()
        vim.api.nvim_input_mouse("left", "release", "", 0, row, col)
      end
    end))
    vim.api.nvim_input_mouse("left", "press", "", 0, row, col)
  ]],
    recorder.top,
    10
  )
  ui:wait_until(function()
    return ui:lua("return released")
  end, 5000, "the release goes in amid the scroll")
  ui:wait_until(function()
    return ui:lua("return vim.fn.line('.') == 1 and vim.fn.line('w0') == 1")
  end, 5000, "the cursor and the view reach row 1")
end)

t:run()

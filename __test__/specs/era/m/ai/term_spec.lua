local support = require("__test__.specs.era.m.ai._support.ai")
local harness = require("__test__.support.harness")
local t = harness.new()

---Scrolls the current window, which shows `session`, twelve columns into a line wider than the window; the deferred
---focus of the selected session resets the scroll.
---@param session                       era.m.ai.term.IMeta
---@return nil
local function scroll(session)
  local winnr = vim.api.nvim_get_current_win()
  vim.api.nvim_set_option_value("wrap", false, { win = winnr, scope = "local" })
  vim.api.nvim_chan_send(session.jobid, string.rep("x", 120))
  vim.fn.winrestview({ leftcol = 12 })
  t.assert_eq(12, vim.fn.winsaveview().leftcol, "horizontal scroll set")
end

---The only window that shows `session`; the case fails when none or several do.
---@param session                       era.m.ai.term.IMeta
---@return integer
local function window_of(session)
  local winnrs = vim.fn.win_findbuf(session.bufnr) ---@type integer[]
  t.assert_eq(1, #winnrs, "one window shows the session")
  return winnrs[1]
end

t:test("reopening a hidden live session restores its buffer without restarting the job", function()
  local term, calls = support.term(t)
  local winnrs = vim.api.nvim_list_wins()
  local first = support.open(term, "A")
  local bufnr = first.bufnr
  local jobid = first.jobid
  term.hide()
  t.assert_eq(0, #vim.fn.win_findbuf(bufnr), "hidden window")

  local reopened = support.open(term, "A")
  t.assert_eq(1, #vim.fn.win_findbuf(reopened.bufnr), "reopened window")
  t.assert_true(reopened == first, "same session metadata")
  t.assert_eq(jobid, reopened.jobid, "same job")
  t.assert_eq(1, calls.starts, "no second process")
  t.assert_eq(1, #vim.fn.win_findbuf(bufnr), "session buffer is displayed")
  term.hide()
  t.assert_same(winnrs, vim.api.nvim_list_wins(), "hide closes the reopened window")
end)

t:test("switching between live sessions shows and focuses the selected session in the shared window", function()
  local term, calls = support.term(t)
  local first = support.open(term, "A")
  local second = support.open(term, "B")
  calls.schedule.drain()
  local winnr = window_of(second)
  support.open(term, "A")
  scroll(first)
  calls.schedule.drain()
  t.assert_same({ winnr }, vim.fn.win_findbuf(first.bufnr), "shared window reused")
  t.assert_eq(first.bufnr, vim.api.nvim_win_get_buf(winnr), "selected buffer")
  t.assert_eq(0, vim.fn.winsaveview().leftcol, "the reselected session takes the deferred focus")
  t.assert_eq(2, calls.starts, "each session starts once")
end)

t:test("closing a background session preserves the foreground session and window", function()
  local term, calls = support.term(t)
  local first = support.open(term, "A")
  local first_bufnr = first.bufnr
  local second = support.open(term, "B")
  local winnr = window_of(second)
  term.on_closed(first)

  t.assert_true(vim.api.nvim_win_is_valid(winnr), "foreground window remains visible")
  t.assert_same({ winnr }, vim.fn.win_findbuf(second.bufnr), "foreground window is retained")
  t.assert_eq(second.bufnr, vim.api.nvim_win_get_buf(winnr), "foreground buffer is retained")
  t.assert_false(vim.api.nvim_buf_is_valid(first_bufnr), "background buffer released")
  t.assert_eq(1, calls.stops, "background job stopped once")
  t.assert_eq("A", calls.detached[1], "only background source detached")
  t.assert_eq(1, #calls.detached, "reentrant exit is ignored")
  scroll(second)
  calls.schedule.drain()
  t.assert_eq(0, vim.fn.winsaveview().leftcol, "the foreground session keeps its deferred focus")
end)

t:test("late close callbacks cannot remove a replacement session with the same uuid", function()
  local term, calls = support.term(t)
  local winnrs = vim.api.nvim_list_wins()
  local first = support.open(term, "A")
  term.on_closed(first)
  t.assert_same(winnrs, vim.api.nvim_list_wins(), "closed foreground window")
  local replacement = support.open(term, "A")
  local winnr = window_of(replacement)
  term.on_closed(first)
  calls.schedule.drain()

  t.assert_true(term.get("A") == replacement, "replacement still registered")
  t.assert_true(vim.api.nvim_win_is_valid(winnr), "replacement window survives stale cleanup")
  t.assert_same({ winnr }, vim.fn.win_findbuf(replacement.bufnr), "replacement buffer")
  t.assert_eq(1, calls.stops, "old process stopped once")
  t.assert_eq(1, #calls.detached, "old source detached once")
  term.hide()
  t.assert_same(winnrs, vim.api.nvim_list_wins(), "hide still closes the replacement window")
end)

t:test("deferred focus does not steal focus after the user switches windows", function()
  local term, calls = support.term(t)
  local source_winnr = vim.api.nvim_get_current_win()
  support.open(term, "A")
  vim.api.nvim_set_current_win(source_winnr)
  calls.schedule.drain()
  t.assert_eq(source_winnr, vim.api.nvim_get_current_win(), "newer user focus wins")
end)

t:test("focus resets horizontal scroll on the selected terminal", function()
  local term, calls = support.term(t)
  local session = support.open(term, "A")
  calls.schedule.drain()
  scroll(session)
  support.open(term, "A")
  calls.schedule.drain()
  t.assert_eq(0, vim.fn.winsaveview().leftcol, "terminal starts from its first column")
end)

t:test("failed startup cleanup does not hide a subsequently opened session", function()
  local term, calls = support.term(t)
  local winnrs = vim.api.nvim_list_wins()
  calls.fail = true
  support.open(term, "A")
  calls.fail = false
  local second = support.open(term, "B")
  local winnr = window_of(second)
  scroll(second)
  calls.schedule.drain()
  t.assert_nil(term.get("A"), "failed session released")
  t.assert_true(term.get("B") == second, "successful session retained")
  t.assert_true(vim.api.nvim_win_is_valid(winnr), "successful session remains visible")
  t.assert_same({ winnr }, vim.fn.win_findbuf(second.bufnr), "successful session remains displayed")
  t.assert_eq(0, vim.fn.winsaveview().leftcol, "the successful session keeps its deferred focus")
  t.assert_eq(1, #calls.reports.error, "startup failure reported once")
  term.hide()
  t.assert_same(winnrs, vim.api.nvim_list_wins(), "hide still closes the successful session's window")
end)

t:run()

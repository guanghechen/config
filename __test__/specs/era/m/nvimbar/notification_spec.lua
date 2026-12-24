local t = require("__test__.support.harness").new()
local nvimbar = require("__test__.specs.era.m.nvimbar._support.nvimbar")
local Future = require("stl.c.future")

nvimbar.with_runtime(t, "/test")

---@param value                         integer
---@return era.m.nvimbar.INvimbarContext
local function context(value)
  return {
    winnr = 10,
    bufnr = 20,
    tabnr = 30,
    cwd = "/test",
    filename = "test.lua",
    filepath = "test.lua",
    filetype = "lua",
    mode = "n",
    mode_name = "NORMAL",
    cursor = { 1, 0 },
    line_count = 1,
    changedtick = value,
  }
end

---@return era.m.nvimbar.IRawComponent
local function definition()
  return {
    name = "test",
    refresh = function(ctx)
      local text = tostring(ctx.changedtick)
      return { text = text, hltext = text }
    end,
  }
end

---@param clock                         __test__.specs.era.m.nvimbar._support.nvimbar.IClock
---@param source                        era.m.nvimbar.IComponentSource
---@return era.m.nvimbar.Component
---@return { at: number, context: era.m.nvimbar.INvimbarContext }[]
local function component(clock, source)
  local seen = {}
  local runtime = clock.Component.new(source, function(ctx)
    seen[#seen + 1] = { at = clock.now, context = ctx }
  end, function()
    return true
  end)
  t:defer(function()
    runtime:dispose()
  end)
  return runtime, seen
end

-- Only the window, so that a call can end an argument list.
---@return integer
local function window()
  return (nvimbar.window(t))
end

---@param clock                         __test__.specs.era.m.nvimbar._support.nvimbar.IClock
---@param winnr                         integer
---@return era.m.nvimbar.Nvimbar
---@return { at: number, text: string }[]
---@return fun(): integer
local function bar(clock, winnr)
  local seen, layouts = {}, 0
  local result = nvimbar.bar(t, clock.Nvimbar, winnr, {
    get_max_width = function()
      layouts = layouts + 1
      return 20
    end,
    on_fulfilled = function(text)
      seen[#seen + 1] = { at = clock.now, text = text }
    end,
  })
  return result, seen, function()
    return layouts
  end
end

t:test("immediate notifications follow each committed snapshot", function()
  local clock = nvimbar.clock(t)
  local runtime, seen = component(clock, definition())
  runtime:request(context(1))
  clock:advance(1)
  t.assert_eq(1, #seen)
  runtime:request(context(2))
  clock:advance(2)
  t.assert_eq(2, #seen)
  t.assert_eq(2, seen[2].context.changedtick)
end)

t:test("bar publications have a fixed trailing deadline and include the latest snapshot", function()
  local clock = nvimbar.clock(t)
  local target, seen, layouts = bar(clock, window())
  local value = "A"
  target:place({
    position = "left",
    component = {
      name = "value",
      refresh = function()
        return { text = value, hltext = value }
      end,
    },
  })
  target:refresh()
  clock:advance(0)
  clock:advance(1)
  clock:advance(1)
  t.assert_true(target:snapshot():find("A", 1, true))
  local before = layouts()
  value = "B"
  target:refresh()
  clock:advance(2)
  value = "C"
  target:refresh()
  clock:advance(3)
  clock:advance(16)
  t.assert_eq(before, layouts(), "requests and completions do not each lay out the bar")
  clock:advance(17)
  t.assert_eq(before + 1, layouts())
  t.assert_true(target:snapshot():find("C", 1, true))
  t.assert_eq(17, seen[#seen].at)
  t.assert_eq(1, clock.timers)
end)

t:test("a component wakes only the bar or fork that placed it", function()
  local clock = nvimbar.clock(t)
  local first = bar(clock, window())
  local second, second_seen = bar(clock, window())
  ---@type era.m.nvimbar.IRawComponent
  local source = {
    name = "value",
    refresh = function()
      return { text = "READY", hltext = "READY" }
    end,
  }
  first:place({ position = "left", component = source })
  local fork = first:fork(window())
  local seen = {}
  t:patch_table(fork, "_on_fulfilled", function(text)
    seen[#seen + 1] = text
  end)
  first:refresh()
  clock:advance(0)
  clock:advance(1)
  clock:advance(1)
  clock:advance(2)
  clock:advance(2)
  t.assert_true(first:snapshot():find("READY", 1, true))
  t.assert_true(fork:snapshot():find("READY", 1, true))
  t.assert_true(#seen > 0)
  t.assert_eq("", second:snapshot())
  t.assert_eq(0, #second_seen)
end)

t:test("disposing a bar cancels its delayed publication", function()
  local clock = nvimbar.clock(t)
  local target, seen = bar(clock, window())
  target:refresh()
  clock:advance(0)
  local before = #seen
  target:refresh()
  target:dispose()
  clock:advance(20)
  clock:advance(40)
  t.assert_eq(before, #seen)
end)

for _, throttled in ipairs({ false, true }) do
  t:test("latest scope publishes after its work when " .. (throttled and "throttled" or "queued"), function()
    local clock = nvimbar.clock(t)
    local first, second, third = window(), window(), window()
    local current = first
    local target, seen = bar(clock, first)
    t:patch_table(target, "_get_preset_context", function()
      return { winnr = current }
    end)
    target:place({
      position = "left",
      component = {
        name = "scope",
        refresh = function(ctx)
          -- Leave publication queued so a newer scope can request work in the next turn.
          if not throttled and ctx.winnr == second then
            clock.now = clock.now + 2
          end
          local text = ctx.winnr == first and "FIRST" or ctx.winnr == second and "SECOND" or "THIRD"
          return { text = text, hltext = text }
        end,
      },
    })
    target:refresh()
    clock:advance(1)
    clock:advance(1)
    t.assert_eq("FIRST%=", target:snapshot())
    local before = #seen
    clock:advance(throttled and 15 or 20)
    current = second
    target:refresh()
    clock:advance(throttled and 16 or 21)
    current = third
    target:refresh()
    clock:advance(throttled and 17 or 24)
    clock:advance(clock.now)
    t.assert_eq("THIRD%=", target:snapshot())
    for i = before + 1, #seen do
      t.assert_true(seen[i].text ~= "%=", "scope change emitted an empty frame")
    end
  end)
end

t:test("retry after initial cancellation publishes ready content before the draw deadline", function()
  local clock = nvimbar.clock(t)
  local target, seen = bar(clock, window())
  local refreshes = 0
  target:place({
    position = "left",
    component = {
      name = "retry",
      refresh = function()
        refreshes = refreshes + 1
        return { text = "READY", hltext = "READY" }
      end,
    },
  })
  target:refresh()
  target:cancel_refresh()
  clock:advance(0)
  t.assert_eq(0, refreshes, "the cancelled request never runs")
  clock:advance(1)
  target:refresh()
  clock:advance(2)
  clock:advance(2)
  t.assert_eq(1, refreshes)
  t.assert_eq("READY%=", target:snapshot())
  t.assert_eq(2, seen[#seen].at, "cancellation must not consume the first-result publication")
end)

t:test("queued publication does not wait for an unresolved provider", function()
  local clock = nvimbar.clock(t)
  local target, seen = bar(clock, window())
  local resolve
  target:place({
    position = "left",
    component = {
      name = "async",
      refresh = function()
        local future
        future, resolve = Future.new_with_resolver()
        return future
      end,
    },
  })
  target:refresh()
  clock:advance(0)
  t.assert_eq(0, #seen, "publication follows the queued provider call")
  clock:advance(1)
  clock:advance(2)
  t.assert_eq("%=", seen[1].text, "pending I/O does not keep another owner's frame")
  resolve({ text = "READY", hltext = "READY" })
  clock:advance(2)
  t.assert_eq("READY%=", target:snapshot())
end)

t:test("a refresh burst publishes the latest data once", function()
  local clock = nvimbar.clock(t)
  local target, seen = bar(clock, window())
  local value, refreshes = "INITIAL", 0
  target:place({
    position = "left",
    component = {
      name = "burst",
      refresh = function()
        refreshes = refreshes + 1
        return { text = value, hltext = value }
      end,
    },
  })
  target:refresh()
  clock:advance(1)
  clock:advance(1)
  local before = #seen
  -- Past the draw interval, the publication runs right after the queued work. Holding the scheduled turn leaves the
  -- publication task that the first result cancelled queued ahead of the burst.
  clock:advance(20, true)
  for index = 1, 20 do
    value = tostring(index)
    target:refresh()
  end
  clock:advance(21)
  clock:advance(21)
  t.assert_eq("20%=", target:snapshot())
  t.assert_eq(2, refreshes, "only the latest queued request reaches the provider")
  t.assert_eq(before + 1, #seen, "discarded publication jobs do not consume additional turns")
end)

t:test("a window change after data completion refreshes the owner before publication", function()
  local clock = nvimbar.clock(t)
  local first, second = window(), window()
  local current = first
  local target, seen = bar(clock, first)
  t:patch_table(target, "_get_preset_context", function()
    return { winnr = current }
  end)
  target:place({
    position = "left",
    component = {
      name = "owner",
      refresh = function(ctx)
        local text = ctx.winnr == first and "FIRST" or "SECOND"
        return { text = text, hltext = text }
      end,
    },
  })
  target:refresh()
  clock:advance(1)
  current = second
  clock:advance(1)
  clock:advance(2)
  clock:advance(2)
  t.assert_eq("SECOND%=", target:snapshot(), "publication must refresh a changed owner without another dirty event")
  for _, publication in ipairs(seen) do
    t.assert_eq("SECOND%=", publication.text, "obsolete publication must not clear or overwrite the target")
  end
end)

t:test("continuous same-scope refreshes cannot starve a queued publication", function()
  local clock = nvimbar.clock(t)
  local target, seen = bar(clock, window())
  local value = 0
  target:place({
    position = "left",
    component = {
      name = "busy",
      refresh = function()
        if value > 0 then
          clock.now = clock.now + 2
        end
        local text = tostring(value)
        return { text = text, hltext = text }
      end,
    },
  })
  target:refresh()
  clock:advance(1)
  clock:advance(1)
  local before = #seen
  clock:advance(20)
  for index = 1, 12 do
    value = index
    target:refresh()
    clock:advance(clock.now + 1)
    clock:advance(clock.now)
  end
  t.assert_true(#seen > before, "same-scope input must not keep moving publication behind newer work")
  clock:advance(100)
  clock:advance(100)
  t.assert_eq("12%=", target:snapshot())
end)

t:run()

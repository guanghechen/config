---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.m.nvimbar.component.lint" ---@type string

local btn = stl.nvim.fn.btn
local txt = stl.nvim.fn.txt

local disabled_linters = {} ---@type table<string, boolean>

---@return string[]
local function get_available_linters(context)
  local lint = package.loaded["lint"]
  if lint == nil then
    return {}
  end

  local filetype = context and context.filetype
    or vim.api.nvim_get_option_value("filetype", { buf = vim.api.nvim_get_current_buf() })
  local names = lint._resolve_linter_by_ft(filetype) ---@type string[]
  names = vim.list_slice(names)
  vim.list_extend(names, lint.linters_by_ft["_"] or {})
  vim.list_extend(names, lint.linters_by_ft["*"] or {})
  return names
end

---@return string[]
local function get_running_linters()
  local lint = package.loaded["lint"]
  if lint == nil then
    return {}
  end
  return lint.get_running()
end

---@param name                          string
---@return boolean
local function is_linter_enabled(name)
  return not disabled_linters[name]
end

---@param name                          string
---@return nil
local function toggle_linter(name)
  disabled_linters[name] = not disabled_linters[name]
  local lint = package.loaded["lint"]
  if disabled_linters[name] then
    -- nvim-lint replaces only the diagnostics of the linters it runs, so a switched-off one leaves its own behind.
    if lint ~= nil then
      vim.diagnostic.reset(lint.get_namespace(name))
    end
  else
    dot.state.status.lint_schedule_nr:next(vim.api.nvim_get_current_buf())
  end
  dot.state.status.dirtier_statusline:mark_dirty()
end

---@type string
local fn_open_selector = dot.G.register_anonymous_fn(function()
  local linters = get_available_linters() ---@type string[]
  if #linters == 0 then
    stl.reporter.info({
      from = "era.m.nvimbar.component.lint",
      message = "No linters available for this filetype",
    })
    return
  end

  local items = {} ---@type { name: string, enabled: boolean }[]
  for _, name in ipairs(linters) do
    table.insert(items, { name = name, enabled = is_linter_enabled(name) })
  end

  vim.ui.select(items, {
    prompt = "Toggle Linter",
    format_item = function(item)
      local icon = item.enabled and "✓ " or "  "
      return icon .. item.name
    end,
  }, function(choice)
    if choice then
      toggle_linter(choice.name)
    end
  end)
end)

---@class era.m.nvimbar.component.lint
local M = {}

M.disabled_linters = disabled_linters
M.is_linter_enabled = is_linter_enabled

---@param position                      stl.t.NvimbarPositionEnum
---@return era.m.nvimbar.IRawComponent
function M.status(position)
  local hln_icon_active = position .. "_lint_icon_active" ---@type string
  local hln_icon_inactive = position .. "_lint_icon_inactive" ---@type string
  local hln_text = position .. "_lint_text" ---@type string

  ---@type era.m.nvimbar.IRawComponent
  local component = {
    name = "lint:status",

    will_change = function(context, _, snapshot)
      return not vim.deep_equal(get_running_linters(), snapshot.running)
        or not vim.deep_equal(get_available_linters(context), snapshot.available)
        or not vim.deep_equal(disabled_linters, snapshot.disabled)
    end,
    refresh = function(context)
      local running = get_running_linters() ---@type string[]
      local available = get_available_linters(context) ---@type string[]

      local enabled_names = {} ---@type string[]
      for _, name in ipairs(available) do
        if is_linter_enabled(name) then
          table.insert(enabled_names, name)
        end
      end

      local icon = " " ---@type string
      local display_text ---@type string
      local hln_icon ---@type string

      if #running > 0 then
        display_text = table.concat(running, ",")
        hln_icon = hln_icon_active
      elseif #enabled_names > 0 then
        display_text = table.concat(enabled_names, ",")
        hln_icon = hln_icon_active
      else
        display_text = ""
        hln_icon = hln_icon_inactive
      end

      local text = icon .. display_text ---@type string
      local hl_text = btn(txt(icon, hln_icon) .. txt(display_text, hln_text), fn_open_selector) ---@type string
      return {
        text = text,
        hltext = hl_text,
        running = vim.list_slice(running),
        available = available,
        disabled = vim.deepcopy(disabled_linters),
      }
    end,
  }
  return component
end

return M

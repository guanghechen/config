---@diagnostic disable: invisible

local S = era.m.notepad

local __module_name__ = "era.m.notepad.action" ---@type string

---@type era.m.notepad.View
local widget = S.View.new({ name = "notepad.default" })

local o_search_pattern = stl.c.Observable.from_value("") ---@type stl.c.Observable
local o_flag_fuzzy = stl.c.Observable.from_value(true) ---@type stl.c.Observable
local o_flag_regex = stl.c.Observable.from_value(false) ---@type stl.c.Observable
local o_flag_case_sensitive = stl.c.Observable.from_value(false) ---@type stl.c.Observable

if widget:current_item() == nil then
  local first_uuid = widget:at(1) ---@type string|nil
  if first_uuid == nil or not widget:focus_uuid(first_uuid) then
    widget:create(nil)
  end
end

---@param args                          string|nil
---@return integer|nil
local function resolve_step(args)
  if args == nil or #args == 0 then
    return nil
  end
  local ok, value = pcall(tonumber, args)
  if not ok or value == nil then
    return nil
  end
  value = math.floor(value)
  return value < 1 and 1 or value
end

---@class era.m.notepad.action
local M = {}

---@param content                       string
---@return nil
function M.append_content(content)
  if type(content) ~= "string" or #content == 0 then
    return
  end

  widget:append_content(nil, content)
  widget:focus()
end

---@return nil
function M.close()
  widget:close()
end

---@return nil
function M.create()
  local store = widget:get_store()

  local prefix = S.Store.default_item_name() ---@type string
  local name_default = string.format("%s-%d", prefix, math.max(1, widget:size() + 1)) ---@type string
  vim.ui.input({
    prompt = "Enter notepad name (create or navigate):",
    default = name_default,
  }, function(input)
    if input == nil then
      return
    end

    local name = vim.trim(input) ---@type string
    local item ---@type era.m.notepad.state.INotepadItemState|nil
    if #name == 0 then
      item = widget:create(nil)
    else
      item = store:retrieve_by_name(name, true)
      if item == nil then
        stl.reporter.error({
          from = __module_name__,
          subject = "create",
          message = string.format("Failed to create or retrieve notepad '%s'.", name),
        })
        return
      end
      widget:focus_uuid(item.uuid)
    end

    if item == nil then
      return
    end

    widget:focus()

    local ok = widget:flush()
    if ok then
      stl.reporter.info({
        from = __module_name__,
        subject = "create",
        message = string.format("Opened notepad '%s'.", item.name),
      })
    else
      stl.reporter.warn({
        from = __module_name__,
        subject = "create",
        message = string.format("Opened notepad '%s', but failed to save.", item.name),
      })
    end
  end)
end

---@return nil
function M.destroy()
  local item = widget:current_item() ---@type era.m.notepad.state.INotepadItemState|nil
  if item == nil then
    stl.reporter.warn({
      from = __module_name__,
      subject = "destroy",
      message = "No notepad item available to destroy.",
    })
    return
  end

  local prompt = string.format("Delete the notepad (%s)? (y/N): ", item.name) ---@type string
  vim.ui.input({
    inputtype = "confirmation",
    prompt = prompt,
    relative = "editor",
    row = 3,
    col = math.floor((vim.o.columns - #prompt) / 2),
  }, function(answer)
    if answer == nil then
      return
    end

    answer = vim.trim(answer:lower())
    if answer:sub(1, 1) ~= "y" then
      return
    end

    if widget:size() <= 1 then
      widget:create(nil)
    end

    local item_name = item.name ---@type string
    if widget:remove(item.uuid) then
      local ok = widget:flush()
      if ok then
        stl.reporter.info({
          from = __module_name__,
          subject = "destroy",
          message = string.format("Removed notepad '%s'.", item_name),
        })
      else
        stl.reporter.warn({
          from = __module_name__,
          subject = "destroy",
          message = string.format("Removed notepad '%s', but failed to save.", item_name),
        })
      end
    end
  end)
end

---@param index                         integer
---@return boolean
function M.focus_index(index)
  local ok = widget:focus_index(index) ---@type boolean
  if ok then
    widget:focus()
  end
  return ok
end

---@param step                          string|nil
---@return nil
function M.focus_left(step)
  local resolved = resolve_step(step) ---@type integer|nil
  local done = widget:focus_step(-math.max(1, resolved or vim.v.count1 or 1)) ---@type boolean
  if done and widget:isvisible() then
    widget:focus()
  end
end

---@param step                          string|nil
---@return nil
function M.focus_right(step)
  local resolved = resolve_step(step) ---@type integer|nil
  local done = widget:focus_step(math.max(1, resolved or vim.v.count1 or 1)) ---@type boolean
  if done and widget:isvisible() then
    widget:focus()
  end
end

---@return nil
function M.rename()
  local item = widget:current_item() ---@type era.m.notepad.state.INotepadItemState|nil
  if item == nil then
    stl.reporter.warn({
      from = __module_name__,
      subject = "rename",
      message = "No notepad item available to rename.",
    })
    return
  end

  ---@type era.m.input.IOptions
  local input_opts = {
    prompt = "Rename notepad item:",
    default = item.name,
  }

  if widget:isvisible() then
    local winnr = widget:get_winnr() ---@type integer|nil
    if winnr ~= nil and vim.api.nvim_win_is_valid(winnr) then
      local available_width = nil ---@type integer|nil
      local ok_width, width_value = pcall(vim.api.nvim_win_get_width, winnr)
      if ok_width and type(width_value) == "number" then
        available_width = width_value
      else
        local ok_cfg, cfg = pcall(vim.api.nvim_win_get_config, winnr)
        if ok_cfg and type(cfg) == "table" and type(cfg.width) == "number" then
          available_width = cfg.width
        end
      end

      if type(available_width) == "number" and available_width > 0 then
        local max_width = math.max(1, available_width - 2) ---@type integer
        local width = math.min(60, math.max(20, max_width)) ---@type integer
        width = math.min(width, max_width)
        local col = math.max(0, math.floor((available_width - width) / 2)) ---@type integer

        input_opts.relative = "win"
        input_opts.win = winnr
        input_opts.width = width
        input_opts.row = 1
        input_opts.col = col
      else
        input_opts.relative = "win"
        input_opts.win = winnr
        input_opts.row = 1
        input_opts.col = 0
      end
    end
  end

  vim.ui.input(input_opts, function(input)
    if input == nil then
      return
    end

    local name = vim.trim(input) ---@type string
    if widget:rename(item.uuid, name) then
      stl.reporter.info({
        from = __module_name__,
        subject = "rename",
        message = string.format("Renamed notepad to '%s'.", name),
      })
    end
  end)
end

---@return nil
function M.save()
  local ok = widget:save()

  if ok then
    stl.reporter.info({
      from = __module_name__,
      subject = "save",
      message = "Notepad saved successfully.",
    })
  else
    stl.reporter.error({
      from = __module_name__,
      subject = "save",
      message = "Failed to save notepad.",
    })
  end
end

---@return nil
function M.show()
  widget:show()
end

---@param step                          string|nil
---@return nil
function M.swap_left(step)
  local resolved = resolve_step(step) ---@type integer|nil
  widget:swap_left(resolved)
end

---@param step                          string|nil
---@return nil
function M.swap_right(step)
  local resolved = resolve_step(step) ---@type integer|nil
  widget:swap_right(resolved)
end

---@return nil
function M.toggle()
  widget:toggle()
end

---@class era.m.notepad.action.INoteItem : era.m.picker.composer.list.IItem
---@field public data                   era.m.notepad.state.INotepadItemMeta
---@field public text_lower             string

---@return era.m.picker.composer.list.IResetData
local function fetch_notes_data()
  local store = widget:get_store() ---@type era.m.notepad.Store
  local current_item = widget:current_item() ---@type era.m.notepad.state.INotepadItemState|nil
  local items = {} ---@type era.m.notepad.action.INoteItem[]

  for _, note_meta in ipairs(store:list()) do
    items[#items + 1] = {
      uuid = note_meta.uuid,
      text = note_meta.name,
      text_lower = note_meta.name:lower(),
      highlights = {},
      data = note_meta,
    }
  end

  ---@type era.m.picker.composer.list.IResetData
  return {
    items = items,
    uuid_current = current_item and current_item.uuid or nil,
    uuid_present = current_item and current_item.uuid or nil,
  }
end

local notes_picker ---@type era.m.picker.ListComposer|nil
notes_picker = era.m.picker.ListComposer.new({
  name = __module_name__ .. ".note_select",
  permanent = true,
  title = "Select Note",
  height = 0.8,
  width = 120,

  search_pattern = o_search_pattern,
  flag_fuzzy = o_flag_fuzzy,
  flag_regex = o_flag_regex,
  flag_case_sensitive = o_flag_case_sensitive,

  render_preview = function(composer, bufnr, _)
    local lnum_current = composer.result.lnum_current:snapshot() ---@type integer
    local item = composer:retrieve(lnum_current) ---@type era.m.picker.composer.list.IItem|nil
    ---@cast item era.m.notepad.action.INoteItem|nil

    if item == nil then
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "No note selected" })
      ---@type era.m.picker.preview.IDrawResult
      return {
        cursorline = false,
        number = false,
        title = "Preview",
        wrap = false,
      }
    end

    local store = widget:get_store() ---@type era.m.notepad.Store
    local note = store:retrieve(item.data.uuid) ---@type era.m.notepad.state.INotepadItemState|nil

    if note == nil then
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "Failed to load note content" })
      ---@type era.m.picker.preview.IDrawResult
      return {
        cursorline = false,
        number = false,
        title = "Error",
        wrap = false,
      }
    end

    local lines = vim.split(note.content or "", "\n") ---@type string[]
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    vim.api.nvim_set_option_value("filetype", "markdown", { buf = bufnr })

    ---@type era.m.picker.preview.IDrawResult
    return {
      cursorline = false,
      number = true,
      title = string.format(" %s ", note.name),
      wrap = true,
    }
  end,

  on_confirm = function(composer, item)
    ---@cast item era.m.notepad.action.INoteItem
    composer:close()
    if item ~= nil then
      widget:focus_uuid(item.data.uuid)
      widget:focus()
    end
  end,
  on_disposed = function()
    o_search_pattern:dispose()
    o_flag_fuzzy:dispose()
    o_flag_regex:dispose()
    o_flag_case_sensitive:dispose()
  end,
  on_refresh = function(composer)
    local data = fetch_notes_data()
    composer:reset_data(data)
  end,
})

---@return nil
function M.go_backward()
  if not widget:go_backward() then
    stl.reporter.info({
      from = __module_name__,
      subject = "go_backward",
      message = "No previous note in history",
    })
  end
  widget:focus()
end

---@return nil
function M.go_forward()
  if not widget:go_forward() then
    stl.reporter.info({
      from = __module_name__,
      subject = "go_forward",
      message = "No next note in history",
    })
  end
  widget:focus()
end

---@return nil
function M.note_select()
  local data = fetch_notes_data()
  notes_picker:reset_data(data)
  notes_picker:focus()
end

---@param direction                     'h'|'j'|'k'|'l'
---@return integer
local function __split__(direction)
  if direction == "h" then
    vim.o.splitright = false
    vim.cmd("vsplit")
    vim.o.splitright = true
  elseif direction == "j" then
    vim.o.splitbelow = true
    vim.cmd("split")
  elseif direction == "k" then
    vim.o.splitbelow = false
    vim.cmd("split")
    vim.o.splitbelow = true
  else
    vim.o.splitright = true
    vim.cmd("vsplit")
  end
  return vim.api.nvim_get_current_win()
end

---@param direction                     'h'|'j'|'k'|'l'
---@return nil
function M.split(direction)
  local winnr_original = vim.api.nvim_get_current_win() ---@type integer
  if stl.nvim.win.is_float(winnr_original) then
    return
  end

  local winnr_new = __split__(direction) ---@type integer
  local bufnr = widget:ensure_buf() ---@type integer
  vim.api.nvim_win_set_buf(winnr_new, bufnr)

  vim.api.nvim_set_option_value("cursorline", true, { win = winnr_new, scope = "local" })
  vim.api.nvim_set_option_value("list", true, { win = winnr_new, scope = "local" })
  vim.api.nvim_set_option_value("number", true, { win = winnr_new, scope = "local" })
  vim.api.nvim_set_option_value("relativenumber", true, { win = winnr_new, scope = "local" })
  vim.api.nvim_set_option_value("signcolumn", "yes", { win = winnr_new, scope = "local" })
  vim.api.nvim_set_option_value("spell", true, { win = winnr_new, scope = "local" })
  vim.api.nvim_set_option_value("wrap", true, { win = winnr_new, scope = "local" })
  vim.api.nvim_set_option_value("winfixbuf", true, { win = winnr_new, scope = "local" })

  widget:render_winbar_to(winnr_new)
end

return M

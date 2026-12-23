---@diagnostic disable: invisible

local __module_name__ = "era.m.notepad.store" ---@type string

---The notes of the workspace: one Markdown file per note and a metadata index, in one directory.
---@class era.m.notepad.Store
---@field public filepath               string Path to the .__notepad__ metadata file
---@field protected _flush_debounced    stl.timer.IDisposableCallable|nil Debounced flush
---@field protected _state              era.m.notepad.INotepadStoreState|nil Internal state cache
---@field protected _dirty_orders       boolean Track if orders changed
---@field protected _dirty_active       boolean Track if active_uuid changed
---@field protected _dirty_names        boolean Track if a note was renamed
---@field protected _dirpath            string Directory path for notes
---@field protected _metadata_path      string Path to .__notepad__ metadata file
local M = {}
M.__index = M

local FLUSH_DEBOUNCE_MS = 3000 ---@type integer milliseconds
local METADATA_FILENAME = ".__notepad__"
local DEFAULT_ITEM_NAME = "Note"

---Sanitize name to be filesystem-safe
---@param name                          string
---@return string
local function sanitize_filename(name)
  local sanitized = name:gsub('[/\\:*?"<>|]', "_")
  sanitized = sanitized:gsub("^%.+", "_")
  return sanitized
end

---The trimmed `name`, or the default name when that is blank.
---@param name                          string|nil
---@return string
local function normalize_name(name)
  name = type(name) == "string" and vim.trim(name) or ""
  return #name > 0 and name or DEFAULT_ITEM_NAME
end

---Whether a note other than `uuid` already has `name`.
---@param name_to_uuid                  table<string, string>
---@param name                          string
---@param uuid                          string|nil
---@return boolean
local function name_taken(name_to_uuid, name, uuid)
  local owner = name_to_uuid[name]
  return owner ~= nil and owner ~= uuid
end

---Build filename from note name
---@param name                          string
---@return string
local function name_to_filename(name)
  return sanitize_filename(name) .. ".md"
end

---The name of a note created without one.
---@return string
function M.default_item_name()
  return DEFAULT_ITEM_NAME
end

---@param dirpath                       string Directory of the note files and their index
---@return era.m.notepad.Store
function M.new(dirpath)
  local self = setmetatable({}, M)
  self._dirpath = dirpath
  self._metadata_path = dot.path.join(dirpath, METADATA_FILENAME)
  self.filepath = self._metadata_path
  self._state = nil
  self._dirty_orders = false
  self._dirty_active = false
  self._dirty_names = false

  self._flush_debounced = stl.timer.debounce(function()
    self:flush()
  end, FLUSH_DEBOUNCE_MS)

  return self
end

---@type era.m.notepad.Store|nil
local workspace_store = nil

---The notes of the workspace, kept in its data directory.
---@return era.m.notepad.Store
function M.workspace()
  if workspace_store == nil then
    workspace_store = M.new(dot.path.locate_workspace_filepath("notepad"))
  end
  return workspace_store
end

vim.api.nvim_create_autocmd("VimLeavePre", {
  group = stl.nvim.fn.augroup("notepad_flush_on_VimLeavePre"),
  callback = function()
    -- Edits wait for a debounced flush, which quitting would drop.
    if workspace_store == nil then
      return
    end
    local ok, err = pcall(workspace_store.flush, workspace_store)
    if not ok then
      stl.reporter.error({
        from = __module_name__,
        subject = "VimLeavePre",
        message = "Failed to flush notes",
        details = { filepath = workspace_store.filepath, error = tostring(err) },
      })
    end
  end,
})

---Mark orders as dirty (called when orders are modified externally)
---@return nil
function M:mark_orders_dirty()
  self._dirty_orders = true
  self:__schedule_flush__()
end

---@param force                         boolean
---@return era.m.notepad.INotepadStoreState
function M:load(force)
  if self._state ~= nil and not force then
    return self._state
  end

  stl.env.mkdirs(self._dirpath, true)

  local items_map = {} ---@type table<string, era.m.notepad.INotepadItemState>
  local name_to_uuid = {} ---@type table<string, string>
  local orders = {} ---@type string[]
  local active_uuid = nil ---@type string|nil

  local ok, result = pcall(function()
    local raw_data = stl.fs.read_json({
      filepath = self._metadata_path,
      silent_on_bad_path = true,
      silent_on_bad_json = false,
    })

    if type(raw_data) == "table" then
      local raw_items = raw_data.items
      if type(raw_items) == "table" then
        for _, entry in ipairs(raw_items) do
          if type(entry) == "table" then
            local uuid = type(entry.uuid) == "string" and entry.uuid or nil
            if uuid ~= nil and #uuid > 0 then
              local original_name = type(entry.name) == "string" and entry.name or nil
              local name = normalize_name(original_name)

              items_map[uuid] = {
                uuid = uuid,
                name = name,
                content = nil,
                original = nil,
              }
              name_to_uuid[name] = uuid
            end
          end
        end
      end

      local raw_orders = raw_data.orders
      if type(raw_orders) == "table" then
        for _, uuid in ipairs(raw_orders) do
          if type(uuid) == "string" and #uuid > 0 and items_map[uuid] ~= nil then
            orders[#orders + 1] = uuid
          end
        end
      end

      local activated = raw_data.activated_item_uuid
      if type(activated) == "string" and items_map[activated] ~= nil then
        active_uuid = activated
      end
    end

    return true
  end)

  if not ok then
    stl.reporter.error({
      from = __module_name__,
      subject = "Load Failed",
      message = "Failed to load notes metadata",
      details = { filepath = self._metadata_path, error = result },
    })
  end

  local rebuilt = #orders == 0
  if rebuilt then
    -- Without readable metadata the notes on disk are the index; the default note must not write over one.
    local stems = {} ---@type string[]
    for filename, kind in vim.fs.dir(self._dirpath) do
      if kind == "file" and filename:sub(-3) == ".md" then
        stems[#stems + 1] = filename:sub(1, -4)
      end
    end
    table.sort(stems)
    local listed = {} ---@type table<string, boolean>
    for _, stem in ipairs(stems) do
      local name = normalize_name(stem)
      local uuid = name_to_uuid[name]
      if uuid == nil then
        uuid = yoz.fn.uuid()
        items_map[uuid] = { uuid = uuid, name = name, content = nil, original = nil }
        name_to_uuid[name] = uuid
      end
      if not listed[uuid] then
        listed[uuid] = true
        orders[#orders + 1] = uuid
      end
    end
    if #orders > 0 then
      stl.reporter.warn({
        from = __module_name__,
        subject = "Index Rebuilt",
        message = string.format("Rebuilt the notes index from %d note files", #orders),
        details = { filepath = self._metadata_path },
      })
    end
  end

  if #orders == 0 then
    local uuid = yoz.fn.uuid()
    local name = normalize_name(nil)
    local item = {
      uuid = uuid,
      name = name,
      content = "",
      original = "",
    }
    items_map[uuid] = item
    name_to_uuid[name] = uuid
    orders[1] = uuid
    active_uuid = uuid
    self:__save_note_content__(item)
  elseif active_uuid == nil then
    active_uuid = orders[1]
  end

  self._state = {
    items = items_map,
    orders = orders,
    active_uuid = active_uuid,
    name_to_uuid = name_to_uuid,
    note_uuid_history = active_uuid ~= nil and { active_uuid } or {},
    history_index = active_uuid ~= nil and 1 or 0,
  }

  self._dirty_orders = false
  self._dirty_active = false
  self._dirty_names = false

  if rebuilt then
    self._dirty_orders = true
    self:__schedule_flush__()
  end

  return self._state
end

---@return era.m.notepad.INotepadItemMeta[]
function M:list()
  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState
  local result = {} ---@type era.m.notepad.INotepadItemMeta[]

  for _, uuid in ipairs(state.orders) do
    local item = state.items[uuid]
    if item ~= nil then
      result[#result + 1] = {
        uuid = item.uuid,
        name = item.name,
      }
    end
  end

  return result
end

---@return string|nil
function M:get_activated_uuid()
  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState
  return state.active_uuid
end

---@param uuid                          string|nil
---@return boolean
function M:set_activated_uuid(uuid)
  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState

  if uuid == nil then
    state.active_uuid = nil
    self._dirty_active = true
    self:__schedule_flush__()
    return true
  end

  if state.items[uuid] == nil then
    return false
  end

  if state.active_uuid == uuid then
    return true
  end

  state.active_uuid = uuid
  self._dirty_active = true
  self:__schedule_flush__()
  return true
end

---@param uuid                          string
---@param createIfNonexistent           boolean|nil
---@return era.m.notepad.INotepadItemState|nil
function M:retrieve(uuid, createIfNonexistent)
  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState
  local item = state.items[uuid]

  if item == nil and createIfNonexistent then
    return self:create(nil, nil)
  end

  if item ~= nil then
    self:__load_note_content__(item)
  end

  return item
end

---@param name                          string
---@param createIfNonexistent           boolean|nil
---@return era.m.notepad.INotepadItemState|nil
function M:retrieve_by_name(name, createIfNonexistent)
  if type(name) ~= "string" or #name == 0 then
    return nil
  end

  local normalized_name = normalize_name(name)
  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState

  local uuid = state.name_to_uuid[normalized_name]
  if uuid ~= nil then
    local item = state.items[uuid]
    if item ~= nil then
      self:__load_note_content__(item)
    end
    return item
  end

  if createIfNonexistent then
    return self:create(normalized_name, nil)
  end

  return nil
end

---@param name                          string|nil
---@param content                       string|nil
---@return era.m.notepad.INotepadItemState
function M:create(name, content)
  local normalized_name = normalize_name(name)
  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState

  local existing_uuid = state.name_to_uuid[normalized_name]
  local exists, owner = self:__note_file_owner__(normalized_name)
  local existing_item = existing_uuid ~= nil and state.items[existing_uuid] or owner
  if existing_item ~= nil then
    self:__load_note_content__(existing_item)
    return existing_item
  end

  local uuid = yoz.fn.uuid()
  local initial_content = content or ""
  local item = {
    uuid = uuid,
    name = normalized_name,
    content = initial_content,
    original = initial_content,
  }
  if exists then
    -- A note file missing from the index keeps its text.
    item.content, item.original = nil, nil
  end

  state.items[uuid] = item
  state.name_to_uuid[normalized_name] = uuid
  state.orders[#state.orders + 1] = uuid

  if not exists then
    self:__save_note_content__(item)
  end
  self._dirty_orders = true
  self:__schedule_flush__()

  return item
end

---@param uuid                          string
---@param patch                         era.m.notepad.INotepadItemPatch
---@return boolean
function M:update(uuid, patch)
  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState

  local item = state.items[uuid]
  if item == nil then
    return false
  end

  self:__load_note_content__(item)

  local modified = false
  local name_changed = false

  local normalized_name = normalize_name(patch.name)
  if normalized_name ~= item.name then
    local has_conflict = name_taken(state.name_to_uuid, normalized_name, uuid)
      or self:__note_file_taken__(normalized_name, item)
    if has_conflict then
      stl.reporter.warn({
        from = __module_name__,
        subject = "Update Rejected",
        message = string.format("Note with name '%s' already exists", normalized_name),
      })
      return false
    end

    -- The file moves first, so a failed move leaves the name pointing at the content it still has.
    if not self:__rename_note_file__(item.name, normalized_name) then
      return false
    end
    state.name_to_uuid[item.name] = nil
    state.name_to_uuid[normalized_name] = uuid
    item.name = normalized_name
    name_changed = true
    modified = true
  end

  if patch.content ~= item.content then
    item.content = patch.content
    modified = true
  end

  if modified then
    if name_changed then
      self._dirty_names = true
    end

    -- The debounced flush writes the content, as a quit does.
    self:__schedule_flush__()
  end

  return modified
end

---@param uuid                          string
---@param new_name                      string
---@return boolean
function M:rename(uuid, new_name)
  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState

  local item = state.items[uuid]
  if item == nil then
    return false
  end

  self:__load_note_content__(item)

  local normalized_name = normalize_name(new_name)

  if normalized_name == item.name then
    return false
  end

  local has_conflict = name_taken(state.name_to_uuid, normalized_name, uuid)
    or self:__note_file_taken__(normalized_name, item)
  if has_conflict then
    stl.reporter.warn({
      from = __module_name__,
      subject = "Rename Rejected",
      message = string.format("Note with name '%s' already exists", normalized_name),
    })
    return false
  end

  local old_name = item.name
  if not self:__rename_note_file__(old_name, normalized_name) then
    return false
  end
  state.name_to_uuid[item.name] = nil
  state.name_to_uuid[normalized_name] = uuid
  item.name = normalized_name

  self._dirty_names = true
  self:__schedule_flush__()

  return true
end

---@param uuid                          string|nil
---@param text                          string
---@return boolean
function M:append_content(uuid, text)
  if type(text) ~= "string" or #text == 0 then
    return false
  end

  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState

  uuid = uuid or state.active_uuid
  if uuid == nil then
    return false
  end

  local item = state.items[uuid]
  if item == nil then
    return false
  end

  self:__load_note_content__(item)

  local existing = type(item.content) == "string" and item.content or ""
  local new_content = existing .. text

  if new_content == item.content then
    return false
  end

  item.content = new_content
  self:__schedule_flush__()

  return true
end

---@param uuid                          string
---@return boolean
function M:remove(uuid)
  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState

  if #state.orders <= 1 then
    stl.reporter.warn({
      from = __module_name__,
      subject = "Delete Rejected",
      message = "Cannot delete the last note",
    })
    return false
  end

  local item = state.items[uuid]
  if item == nil then
    return false
  end

  -- The file goes first, so a failed delete keeps the note listed with the file it still has.
  if not self:__delete_note_file__(item.name) then
    return false
  end
  state.name_to_uuid[item.name] = nil
  state.items[uuid] = nil
  stl.table.filter_inline(state.orders, function(element)
    return element ~= uuid
  end)

  self._dirty_orders = true
  self:__schedule_flush__()

  return true
end

---@param uuid                          string
---@return nil
function M:push_history(uuid)
  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState

  if state.items[uuid] == nil then
    return
  end

  if state.history_index > 0 and state.history_index < #state.note_uuid_history then
    for i = #state.note_uuid_history, state.history_index + 1, -1 do
      state.note_uuid_history[i] = nil
    end
  end

  if #state.note_uuid_history > 0 and state.note_uuid_history[#state.note_uuid_history] == uuid then
    return
  end

  state.note_uuid_history[#state.note_uuid_history + 1] = uuid
  state.history_index = #state.note_uuid_history
end

---@return string|nil
function M:go_backward()
  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState

  while state.history_index > 1 do
    state.history_index = state.history_index - 1
    local uuid = state.note_uuid_history[state.history_index]

    if uuid ~= nil and state.items[uuid] ~= nil then
      return uuid
    end
  end

  return nil
end

---@return string|nil
function M:go_forward()
  local state = self:load(false) ---@type era.m.notepad.INotepadStoreState

  while state.history_index < #state.note_uuid_history do
    state.history_index = state.history_index + 1
    local uuid = state.note_uuid_history[state.history_index]

    if uuid ~= nil and state.items[uuid] ~= nil then
      return uuid
    end
  end

  return nil
end

---@return boolean
function M:flush()
  if self._state == nil then
    return true
  end

  if self._flush_debounced ~= nil then
    self._flush_debounced:cancel()
  end

  local unsaved = {} ---@type era.m.notepad.INotepadItemState[]
  for _, item in pairs(self._state.items) do
    if item.content ~= nil and item.content ~= item.original then
      unsaved[#unsaved + 1] = item
    end
  end
  local metadata_changed = self._dirty_orders or self._dirty_active or self._dirty_names
  -- Every flush on exit lands here; a notepad only read must not touch the disk.
  if #unsaved == 0 and not metadata_changed then
    return true
  end

  stl.env.mkdirs(self._dirpath, true)

  local saved = true
  for _, item in ipairs(unsaved) do
    saved = self:__save_note_content__(item) and saved
  end

  if metadata_changed then
    local items = {}
    for _, uuid in ipairs(self._state.orders) do
      local item = self._state.items[uuid]
      if item ~= nil then
        items[#items + 1] = {
          uuid = item.uuid,
          name = item.name,
        }
      end
    end

    local save_data = {
      items = items,
      orders = self._state.orders,
      activated_item_uuid = self._state.active_uuid or vim.NIL,
    }

    if not stl.fs.write_json(self._metadata_path, save_data, true) then
      return false
    end

    self._dirty_orders = false
    self._dirty_active = false
    self._dirty_names = false
  end

  return saved
end

----------------------------------------------------------------------------------------------------

---@protected
---@param name                          string
---@return boolean
function M:__delete_note_file__(name)
  local filepath = self:__get_note_path__(name)
  -- `delete()` returns -1 rather than raising, and a note never written has no file to delete.
  if vim.uv.fs_stat(filepath) == nil or vim.fn.delete(filepath) == 0 then
    return true
  end

  stl.reporter.error({
    from = __module_name__,
    subject = "Delete Failed",
    message = "Failed to delete note file",
    details = { filepath = filepath },
  })
  return false
end

---@protected
---@param name                          string
---@return string
function M:__get_note_path__(name)
  return dot.path.join(self._dirpath, name_to_filename(name))
end

---The file of note `name` and the indexed note stored in it. Different names share a file when sanitizing makes them
---equal or the filesystem ignores case, as `todo` and `Todo` on macOS.
---@protected
---@param name                          string
---@return boolean exists
---@return era.m.notepad.INotepadItemState|nil owner
function M:__note_file_owner__(name)
  local stat = vim.uv.fs_stat(self:__get_note_path__(name))
  if stat == nil then
    return false, nil
  end
  for _, item in pairs(self:load(false).items) do
    local own = vim.uv.fs_stat(self:__get_note_path__(item.name))
    if own ~= nil and own.dev == stat.dev and own.ino == stat.ino then
      return true, item
    end
  end
  return true, nil
end

---Whether renaming `item` to `name` would write over a file that is not its own.
---@protected
---@param name                          string
---@param item                          era.m.notepad.INotepadItemState
---@return boolean
function M:__note_file_taken__(name, item)
  local exists, owner = self:__note_file_owner__(name)
  return exists and owner ~= item
end

---@protected
---@param item                          era.m.notepad.INotepadItemState
---@return nil
function M:__load_note_content__(item)
  if item.original ~= nil then
    return
  end

  local filepath = self:__get_note_path__(item.name)
  local ok, content = pcall(function()
    return vim.fn.readfile(filepath)
  end)

  if ok and type(content) == "table" then
    item.content = table.concat(content, "\n")
    item.original = item.content
  else
    item.content = ""
    item.original = ""
  end
end

---@protected
---@param old_name                      string
---@param new_name                      string
---@return boolean
function M:__rename_note_file__(old_name, new_name)
  local old_path = self:__get_note_path__(old_name)
  local new_path = self:__get_note_path__(new_name)

  -- `rename()` returns non-zero rather than raising, and a note never written has no file to move.
  if vim.uv.fs_stat(old_path) == nil or vim.fn.rename(old_path, new_path) == 0 then
    return true
  end

  stl.reporter.error({
    from = __module_name__,
    subject = "Rename Failed",
    message = "Failed to rename note file",
    details = { old_path = old_path, new_path = new_path },
  })
  return false
end

---@protected
---@param item                          era.m.notepad.INotepadItemState
---@return boolean
function M:__save_note_content__(item)
  if item.content == nil then
    return true
  end

  -- Atomic, so a failed write keeps the previous note; every line ends with "\n" as `writefile()` writes it.
  if not stl.fs.write_file(self:__get_note_path__(item.name), item.content .. "\n") then
    return false
  end

  item.original = item.content
  return true
end

---@protected
---@return nil
function M:__schedule_flush__()
  if self._flush_debounced ~= nil then
    self._flush_debounced()
  end
end

return M

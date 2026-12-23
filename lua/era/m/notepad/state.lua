---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.m.notepad.state" ---@type string

local S = era.m.notepad

---@type era.m.notepad.Store|nil
local _store = nil

vim.api.nvim_create_autocmd("VimLeavePre", {
  group = stl.nvim.fn.augroup("notepad_flush_on_VimLeavePre"),
  callback = function()
    -- Edits wait for a debounced flush, which quitting would drop.
    if _store == nil then
      return
    end
    local ok, err = pcall(_store.flush, _store)
    if not ok then
      stl.reporter.error({
        from = __module_name__,
        subject = "VimLeavePre",
        message = "Failed to flush notes",
        details = { filepath = _store.filepath, error = tostring(err) },
      })
    end
  end,
})

---Observable for the currently activated note UUID
---@type stl.c.Observable
local o_activated_uuid = stl.c.Observable.from_value("")

---@class era.m.notepad.state
---@field public o_activated_uuid       stl.c.Observable Observable for activated note UUID
local M = {
  o_activated_uuid = o_activated_uuid,
}

---The notes of the workspace, kept in its data directory.
---@return era.m.notepad.Store
function M.store()
  if _store == nil then
    _store = S.Store.new(dot.path.locate_workspace_filepath("notepad"))
  end
  return _store
end

---Build name-to-uuid index from items
---@param items                         table<string, era.m.notepad.state.INotepadItemState>
---@return table<string, string>
function M.build_name_index(items)
  local name_to_uuid = {} ---@type table<string, string>
  for uuid, item in pairs(items) do
    name_to_uuid[item.name] = uuid
  end
  return name_to_uuid
end

---Check if a name conflicts with another note (excluding current uuid)
---@param name_to_uuid                  table<string, string>
---@param normalized_name               string
---@param current_uuid                  string|nil
---@return boolean has_conflict
---@return string|nil conflicting_uuid
function M.check_name_conflict(name_to_uuid, normalized_name, current_uuid)
  local conflicting_uuid = name_to_uuid[normalized_name]
  if conflicting_uuid ~= nil and conflicting_uuid ~= current_uuid then
    return true, conflicting_uuid
  end
  return false, nil
end

---Focus a note by UUID
---@param uuid                          string|nil Note UUID to focus
---@return boolean success
function M.focus_note(uuid)
  if not M.store():set_activated_uuid(uuid) then
    return false
  end

  o_activated_uuid:next(uuid or "")

  return true
end

---Initialize history stack based on current active UUID
---@param active_uuid                   string|nil
---@return string[]
---@return integer
function M.initialize_history(active_uuid)
  if type(active_uuid) == "string" and #active_uuid > 0 then
    return { active_uuid }, 1
  end
  return {}, 0
end

---Normalize note name with default fallback
---@param name                          string|nil
---@param default_name                  fun(): string
---@return string
function M.normalize_name(name, default_name)
  if type(name) == "string" then
    name = vim.trim(name)
  else
    name = ""
  end
  if #name == 0 then
    return default_name()
  end
  return name
end

---Remove name from index
---@param name_to_uuid                  table<string, string>
---@param name                          string
---@return nil
function M.remove_from_name_index(name_to_uuid, name)
  name_to_uuid[name] = nil
end

---Update name index when renaming a note
---@param name_to_uuid                  table<string, string>
---@param old_name                      string
---@param new_name                      string
---@param uuid                          string
---@return nil
function M.update_name_index(name_to_uuid, old_name, new_name, uuid)
  name_to_uuid[old_name] = nil
  name_to_uuid[new_name] = uuid
end

return M

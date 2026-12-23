---@class era.m.notepad.state.INotepadItemMeta
---@field public uuid                   string Unique identifier (UUID v4)
---@field public name                   string Human-readable name

---@class era.m.notepad.state.INotepadItemState : era.m.notepad.state.INotepadItemMeta
---@field public content                string|nil Note content (nil if not loaded)
---@field public original               string|nil Original content for dirty checking (nil if not loaded)

---@class era.m.notepad.state.INotepadItemPatch
---@field public name                   string Human-readable name
---@field public content                string Note content (markdown format)

---@class era.m.notepad.state.INotepadItemData : era.m.notepad.state.INotepadItemMeta
---@field public content                string Note content (markdown format)

---@class era.m.notepad.state.INotepadStoreState
---@field public items                  table<string, era.m.notepad.state.INotepadItemState> Map of UUID to note items
---@field public orders                 string[] Ordered list of UUIDs
---@field public active_uuid            string|nil Currently active note UUID
---@field public name_to_uuid           table<string, string> Map of normalized name to UUID for fast lookup
---@field public note_uuid_history      string[] Navigation history stack (most recent at end)
---@field public history_index          integer Current position in history (1-based, 0 means no history)

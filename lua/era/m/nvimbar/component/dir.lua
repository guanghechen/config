---@diagnostic disable-next-line: unused-local
local __module_name__ = "era.m.nvimbar.component.dir" ---@type string

local btn = stl.nvim.fn.btn
local txt = stl.nvim.fn.txt

---@class era.m.nvimbar.component.dir.IPathTarget
---@field public id                     integer
---@field public path                   string

-- Current and displayed snapshots own targets; these lookups do not extend their lifetime.
local targets_by_id = setmetatable({}, { __mode = "v" }) ---@type table<integer, era.m.nvimbar.component.dir.IPathTarget>
local targets_by_path = setmetatable({}, { __mode = "v" }) ---@type table<string, era.m.nvimbar.component.dir.IPathTarget>
local target_id = 0
local fn_open_explorer = dot.G.register_anonymous_fn(function(id)
  local target = targets_by_id[id]
  if target ~= nil then
    dot.command.definitions.find.explorer:execute(target.path)
  end
end)

---@class era.m.nvimbar.component.dir
local M = {}

---@param position                      stl.t.NvimbarPositionEnum
---@return era.m.nvimbar.IRawComponent
function M.path(position)
  local hln_blur_sep = position .. "_dir_path_blur_sep" ---@type string
  local hln_blur_text = position .. "_dir_path_blur_text" ---@type string
  local hln_focus_sep = position .. "_dir_path_focus_sep" ---@type string
  local hln_focus_text = position .. "_dir_path_focus_text" ---@type string

  local sep = stl.icon.fillchars.foldclose .. " " ---@type string
  local hl_blur_sep = txt(sep, hln_blur_sep) ---@type string
  local hl_focus_sep = txt(sep, hln_focus_sep) ---@type string

  ---@type era.m.nvimbar.IRawComponent
  local component = {
    name = "dir:path",

    refresh = function(context)
      local meta = dot.buf.resolve(context.bufnr, false) ---@type dot.buf.IMeta|nil
      if meta == nil then
        return { text = "", hltext = "" }
      end

      local relpath_pieces = vim.split(meta.relpath, stl.env.PATH_SEP, { plain = true }) ---@type string[]
      local tabnr = context.tabnr ---@type integer
      local winnr_sourcefile = dot.tab.retrieve_winnr_sourcefile(tabnr) ---@type integer|nil
      local hln_text = winnr_sourcefile == context.winnr and hln_focus_text or hln_blur_text ---@type string
      local hl_text_sep = winnr_sourcefile == context.winnr and hl_focus_sep or hl_blur_sep ---@type string

      local text = "" ---@type string
      local hl_text = "" ---@type string
      local targets = {} ---@type era.m.nvimbar.component.dir.IPathTarget[]
      local N = #relpath_pieces - 1 ---@type integer
      for i = 1, N, 1 do
        local piece = relpath_pieces[i] ---@type string
        local path = dot.path.resolve(context.cwd, table.concat(relpath_pieces, stl.env.PATH_SEP, 1, i))
        local target = targets_by_path[path]
        if target == nil then
          target_id = target_id + 1
          target = { id = target_id, path = path }
          targets_by_id[target_id], targets_by_path[path] = target, target
        end
        targets[i] = target
        local hl_text_piece = btn(txt(piece, hln_text), fn_open_explorer, target.id) ---@type string

        text = text .. piece .. sep
        hl_text = hl_text .. hl_text_piece .. hl_text_sep
      end
      return { text = text, hltext = hl_text, targets = targets }
    end,
  }
  return component
end

return M

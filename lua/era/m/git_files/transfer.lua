---Transfer exactly the displayed files. Rename sources belong to the same transfer; copy sources do not.
---@param root                          string
---@param scope                         era.view.git_files.Scope Source pane.
---@param entries                       era.view.git_files.IMetadata[]
---@return stl.c.Future                 Resolves with whether Git moved them; its failure is reported already.
local function transfer(root, scope, entries)
  local targets, paths = {}, {} ---@type string[], string[]
  for _, entry in ipairs(entries) do
    targets[#targets + 1] = entry.path
    paths[#paths + 1] = entry.path
    if entry.status:find("R", 1, true) and entry.previous then paths[#paths + 1] = entry.previous end
  end
  if #paths == 0 then return stl.c.Future.resolve(false) end
  return era.m.git.index.transfer(root, scope, paths):map(function(result)
    if result.code == 0 then return true end
    era.m.git.index.report_failure(scope == "staged" and "unstage" or "stage", targets, result)
    return false
  end)
end

return transfer

local __module_name__ = "stl.git.act" ---@type string

local exec = require("stl.git.exec")

---@class stl.git.act
local M = {}

---Clone a git repository asynchronously
---@param url                           string
---@param path                          string
---@param branch                        string|nil
---@return stl.c.Future                 Resolves with { ok: boolean, stdout: string, stderr: string }
function M.clone(url, path, branch)
  local args = { "clone", url, "--filter=blob:none", "--origin=origin", "-c", "core.autocrlf=false", "--progress" }
  if branch then vim.list_extend(args, { "--single-branch", "--branch=" .. branch }) end
  args[#args + 1] = yoz.canonical_path.to_os_path(path)
  return exec.exec(args, { keep_output = true }):map(function(result)
    return { ok = result.code == 0, stdout = table.concat(result.lines, "\n"), stderr = result.stderr }
  end)
end

---@param cwd                           string
---@param file                          string
---@param content                       string
---@return stl.c.Future                 Resolves with hash (string|nil)
function M.hash_object(cwd, file, content)
  local args = { "hash-object", "-w", "--path", file, "--stdin" }
  return exec.exec(args, { cwd = cwd, stdin = content, raw = true }):map(function(result)
    local hash = result.code == 0 and (result.lines[1] or ""):match("^([0-9a-fA-F]+)") or nil
    if not hash then
      stl.reporter.warn({
        from = __module_name__,
        subject = "hash_object",
        message = "Failed to hash object",
        details = { file = file, code = result.code, signal = result.signal, stderr = result.stderr },
      })
    end
    return hash
  end)
end

---@param cwd                           string
---@param mode_bits                     string
---@param object_name                   string
---@param relpath                       string
---@param add                           ?boolean
---@return stl.c.Future                 Resolves with boolean (success)
function M.update_index(cwd, mode_bits, object_name, relpath, add)
  local args = { "update-index" } ---@type string[]
  if add then args[#args + 1] = "--add" end
  vim.list_extend(args, { "--cacheinfo", string.format("%s,%s,%s", mode_bits, object_name, relpath) })
  return exec.exec(args, { cwd = cwd }):map(function(result)
    if result.code ~= 0 then
      stl.reporter.warn({
        from = __module_name__,
        subject = "update_index",
        message = "Failed to update index",
        details = { relpath = relpath, code = result.code, signal = result.signal, stderr = result.stderr },
      })
    end
    return result.code == 0
  end)
end

return M

---@diagnostic disable-next-line: unused-local
local __module_name__ = "__test__.support.fs" ---@type string

local M = {}

---Writes `content` to `path`, creating its directories: a string as its bytes, lines as `writefile` writes them.
---@param path                          string
---@param content                       string|string[]
---@return nil
function M.write(path, content)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  if type(content) == "table" then
    content = #content == 0 and "" or table.concat(content, "\n") .. "\n"
  end
  local fd = assert(vim.uv.fs_open(path, "w", 420))
  local written, err = vim.uv.fs_write(fd, content, 0)
  vim.uv.fs_close(fd)
  assert(written == #content, err or "short write: " .. path)
end

---Reads the bytes of `path`.
---@param path                          string
---@return string
function M.read(path)
  local fd = assert(vim.uv.fs_open(path, "r", 0))
  local stat = assert(vim.uv.fs_fstat(fd))
  local data, err = vim.uv.fs_read(fd, stat.size, 0)
  vim.uv.fs_close(fd)
  return assert(data, err)
end

---The real path of `path` as `vim.uv.fs_realpath` resolves it, with `/` separators on Windows as buffer names and
---business-layer paths use; nil and the error when it cannot be resolved.
---@param path                          string
---@return string|nil
---@return string|nil error
function M.realpath(path)
  local realpath, err = vim.uv.fs_realpath(path)
  if realpath == nil then
    return nil, err
  end
  return vim.fn.has("win32") == 1 and (realpath:gsub("\\", "/")) or realpath
end

---Creates a symbolic link at `path` to `target`. A system that refuses to create links, as Windows does without
---Developer Mode or administrator rights, ends the case as skipped.
---@param t                             __test__.support.Harness
---@param target                        string
---@param path                          string
---@param flags                         ?{ dir: boolean?, junction: boolean? }
---@return nil
function M.symlink(t, target, path, flags)
  local linked, err, name = vim.uv.fs_symlink(target, path, flags)
  if name == "EPERM" then
    t.skip("needs permission to create symbolic links")
  end
  assert(linked, err)
end

return M

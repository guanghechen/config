---@meta

---@module 'yoz.fs'
---@class yoz.fs
local M = {}

---Resolves parent aliases, including dangling targets, while preserving missing components and the final entry.
---The native absolute result is for path comparison; unresolvable parents or symlink loops return an error.
---@param path                          string
---@return string|nil
---@return string|nil error
function M.entry_path(path) end

---Returns the suffix within an editor entry namespace, or nil when outside it.
---Uses directory filename rules, including APFS canonical Unicode equivalence.
---Paths must be absolute with parent aliases resolved by entry_path; Unix bytes are preserved.
---@param base                          string
---@param path                          string
---@return string|nil
---@return string|nil error
function M.path_suffix(base, path) end

---Takes an exclusive OS lock on `path`, created with its directory when missing, retrying every 10 ms for up to
---`timeout_ms`.
---`unlock()`, garbage collection or the end of the process releases it, so a crashed holder never keeps it.
---@param path                          string
---@param timeout_ms                    integer
---@return yoz.fs.FileLock|nil
---@return string|nil error
function M.lock(path, timeout_ms) end

---@class yoz.fs.FileLock
local FileLock = {}

---Releases the lock; later calls do nothing.
---@return nil
function FileLock:unlock() end

---@class yoz.fs.IFileItemWithStatus
---@field public type                   string
---@field public name                   string
---@field public perm                   string
---@field public size                   string
---@field public owner                  string
---@field public group                  string
---@field public date                   string

---@class yoz.fs.IReaddirResult
---@field public itself                 yoz.fs.IFileItemWithStatus
---@field public items                  yoz.fs.IFileItemWithStatus[]

---@class yoz.fs.IReaddirError
---@field public error                  string

---@param filepath                      string
---@return string|nil
---@return string|nil
function M.get_filesize(filepath) end

---@param dirpath                       string
---@return yoz.fs.IReaddirResult|nil
---@return yoz.fs.IReaddirError|nil
function M.readdir(dirpath) end

return M

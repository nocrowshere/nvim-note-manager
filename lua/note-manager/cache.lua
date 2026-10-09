-- Persistent vault cache (`.note-manager/cache.mpack`).
--
-- Stores derived, name-independent data per note (frontmatter aliases/tags and
-- code-filtered links) so vault-wide operations don't re-read and re-parse
-- every file. Entries are invalidated with git (index blob hashes + worktree
-- status); non-git vaults fall back to mtime/size.
local M = {}

local VERSION = 3
local DIR = ".note-manager"
local FILE = "cache.mpack"

local function stat(path)
  local mtime = vim.fn.getftime(path)
  local size = vim.fn.getfsize(path)
  if not mtime or mtime < 0 then
    return nil, nil
  end
  return mtime, size
end

---@param root string
---@return string
function M.path(root)
  return root .. "/" .. DIR .. "/" .. FILE
end

---@param root string
---@return table|nil
function M.load(root)
  local f = io.open(M.path(root), "rb")
  if not f then
    return nil
  end
  local blob = f:read("*a")
  f:close()
  if not blob or blob == "" then
    return nil
  end
  local ok, data = pcall(vim.mpack.decode, blob)
  if not ok or type(data) ~= "table" or data.version ~= VERSION then
    return nil
  end
  if type(data.files) ~= "table" then
    data.files = {}
  end
  return data
end

---@param root string
---@param data table
---@return boolean
function M.save(root, data)
  local dir = root .. "/" .. DIR
  vim.fn.mkdir(dir, "p")
  data.version = VERSION
  local ok, blob = pcall(vim.mpack.encode, data)
  if not ok then
    return false
  end
  local path = M.path(root)
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "wb")
  if not f then
    return false
  end
  f:write(blob)
  f:close()
  local renamed = os.rename(tmp, path) ~= nil
  if renamed then
    M.ensure_gitignore(root)
  end
  return renamed
end

---@param root string
function M.clear(root)
  os.remove(M.path(root))
end

---Drop a single note's entry from the cache.
---@param root string
---@param rel string
function M.forget(root, rel)
  local data = M.load(root)
  if data and data.files and data.files[rel] then
    data.files[rel] = nil
    M.save(root, data)
  end
end

---Add the cache directory to the vault's .gitignore (once).
---@param root string
function M.ensure_gitignore(root)
  local git_dir = root .. "/.git"
  if vim.fn.isdirectory(git_dir) ~= 1 and vim.fn.filereadable(git_dir) ~= 1 then
    return
  end
  local path = root .. "/.gitignore"
  local entry = DIR .. "/"
  local lines = (vim.fn.filereadable(path) == 1) and vim.fn.readfile(path) or {}
  for _, line in ipairs(lines) do
    local t = vim.trim(line)
    if t == entry or t == DIR or t == "/" .. DIR or t == "/" .. DIR .. "/" then
      return
    end
  end
  lines[#lines + 1] = entry
  vim.fn.writefile(lines, path)
end

---Load the cache and invalidate entries whose file changed (git-aware).
---Derived fields (aliases/tags/links) are cleared on change and recomputed lazily.
---@param root string
---@param files table[] list of { rel, path }
---@return table data
---@return boolean dirty
function M.sync(root, files)
  local git = require("note-manager.git")
  local data = M.load(root) or { version = VERSION, head = nil, files = {} }
  local dirty = false

  local in_repo = git.root(root) ~= nil
  local index = in_repo and git.index_hashes(root) or {}
  local modified, untracked = {}, {}
  if in_repo then
    modified, untracked = git.status(root)
  end
  local head = in_repo and git.head(root) or nil

  local present = {}
  for _, f in ipairs(files) do
    present[f.rel] = f.path
  end

  for rel in pairs(data.files) do
    if not present[rel] then
      data.files[rel] = nil
      dirty = true
    end
  end

  for _, f in ipairs(files) do
    local rel, path = f.rel, f.path
    local entry = data.files[rel]
    local hash = index[rel]
    local reset = false

    if not entry then
      reset = true
    elseif not in_repo then
      local mtime, size = stat(path)
      if entry.mtime ~= mtime or entry.size ~= size then
        reset = true
      end
    elseif modified[rel] or untracked[rel] then
      local mtime, size = stat(path)
      if entry.mtime ~= mtime or entry.size ~= size then
        reset = true
      end
    elseif hash then
      if entry.hash ~= hash then
        reset = true
      end
    else
      reset = true
    end

    if reset then
      local mtime, size = stat(path)
      data.files[rel] = { mtime = mtime, size = size, hash = hash }
      dirty = true
    end
  end

  if in_repo and data.head ~= head then
    data.head = head
    dirty = true
  end
  return data, dirty
end

return M

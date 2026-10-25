-- Remove (delete) the current note and purge it from the caches.
local M = {}

local function root_rel(path)
  local dir = vim.fn.fnamemodify(path, ":h")
  local root = require("note-manager.git").root(dir) or dir
  local prefix = root .. "/"
  if path:sub(1, #prefix) ~= prefix then
    return nil
  end
  return root, path:sub(#prefix + 1)
end

---Delete the current note's file and forget it everywhere.
---@param opts table|nil { force?, bufnr? }
---@return boolean
function M.remove(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    vim.notify("note_manager: current buffer has no file", vim.log.levels.WARN)
    return false
  end
  if vim.fn.filereadable(path) == 0 then
    vim.notify("note_manager: file not found: " .. path, vim.log.levels.WARN)
    return false
  end

  if not opts.force then
    local choice = vim.fn.confirm(
      ("Remove %s?"):format(vim.fn.fnamemodify(path, ":t")),
      "&Yes\n&No",
      2
    )
    if choice ~= 1 then
      return false
    end
  end

  local root, rel = root_rel(path)
  if vim.fn.delete(path) ~= 0 then
    vim.notify("note_manager: could not delete " .. path, vim.log.levels.ERROR)
    return false
  end

  pcall(vim.api.nvim_buf_delete, bufnr, { force = true })

  if root and rel then
    require("note-manager.cache").forget(root, rel)
    require("note-manager.history").forget(root, rel)
  end
  require("note-manager.complete").invalidate()
  require("note-manager.maps").invalidate()
  require("note-manager.health").invalidate()
  require("note-manager.tasks").invalidate()
  require("note-manager.dashboard").refresh()
  require("note-manager.breadcrumb").refresh()

  vim.notify("note_manager: removed " .. vim.fn.fnamemodify(path, ":t"))
  return true
end

return M

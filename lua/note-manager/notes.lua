-- Create new notes, optionally rendered from a template.
local M = {}

local function has_known_ext(name, extensions)
  local ext = name:match("%.([^.]+)$")
  if not ext then
    return false
  end
  for _, e in ipairs(extensions) do
    if ext:lower() == e:lower() then
      return true
    end
  end
  return false
end

---Create a note.
---@param opts table { name, root?, dir?, path?, template?, open? }
---@return string|nil path
function M.create(opts)
  opts = opts or {}
  local config = require("note-manager.config").get()
  local git = require("note-manager.git")

  local current = opts.path or vim.api.nvim_buf_get_name(0)
  local root = opts.root
  if not root then
    if current ~= "" then
      local dir = vim.fn.fnamemodify(current, ":h")
      root = git.root(dir) or dir
    else
      root = git.root() or vim.fn.getcwd()
    end
  end

  local raw = vim.trim(opts.name or "")
  if raw == "" then
    return nil
  end

  local title = raw
  if has_known_ext(raw, config.extensions or { "md" }) then
    title = raw:gsub("%.[^%.]+$", "")
  end

  -- A "/" in the name creates subfolders.
  local folder, base = title:match("^(.*)/([^/]+)$")
  local final_title = base or title

  local dest = opts.dir
  if not dest then
    if current ~= "" and current:sub(1, #root + 1) == root .. "/" then
      dest = vim.fn.fnamemodify(current, ":h")
    else
      dest = root
    end
  end
  if folder and folder ~= "" then
    dest = dest .. "/" .. folder
  end

  local path = dest .. "/" .. final_title .. (config.link_extension or ".md")
  if vim.fn.filereadable(path) == 1 then
    vim.notify(("note_manager: %s already exists"):format(vim.fn.fnamemodify(path, ":.")), vim.log.levels.WARN)
    return nil
  end

  local content = require("note-manager.template").render_for(
    root,
    final_title,
    dest,
    opts.template,
    opts.content
  )
  if not content then
    content = "# " .. final_title .. "\n"
  end

  vim.fn.mkdir(dest, "p")
  local lines = vim.split((content:gsub("\n$", "")), "\n", { plain = true })
  local ok = pcall(vim.fn.writefile, lines, path)
  if not ok then
    vim.notify("note_manager: could not create " .. path, vim.log.levels.ERROR)
    return nil
  end

  if opts.open ~= false then
    vim.cmd("edit " .. vim.fn.fnameescape(path))
  end
  require("note-manager.complete").invalidate()
  require("note-manager.tasks").invalidate()
  vim.notify(("note_manager: created %s"):format(vim.fn.fnamemodify(path, ":.")))
  return path
end

return M

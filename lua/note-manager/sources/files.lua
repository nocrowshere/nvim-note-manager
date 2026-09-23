-- Picker source: every markdown file in the project.
local git = require("note-manager.git")

local M = {}

---Build picker items for the project's markdown files.
---@return string root
---@return table[] items
function M.get(opts)
  opts = opts or {}
  local config = require("note-manager.config").get()
  local root = opts.root or config.root or git.root() or vim.fn.getcwd()

  local files = git.files({
    root = root,
    extensions = config.extensions,
    exclude = config.exclude,
    include_ignored = config.include_ignored,
  })

  local items = {}
  for _, f in ipairs(files) do
    items[#items + 1] = {
      text = f.rel,
      display = f.rel,
      data = { path = f.path, rel = f.rel },
    }
  end
  return root, items
end

return M

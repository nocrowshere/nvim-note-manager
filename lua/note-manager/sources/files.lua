-- Picker source: every markdown file in the project.
local git = require("note-manager.git")
local metadata = require("note-manager.metadata")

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

  local search_aliases = config.search_aliases
  local alias_keys = config.alias_keys or { "aliases", "alias" }
  local max_lines = config.frontmatter_max_lines or 60

  local items = {}
  for _, f in ipairs(files) do
    local aliases = {}
    if search_aliases then
      aliases = metadata.read(f.path, { keys = alias_keys, max_lines = max_lines }).aliases
    end
    items[#items + 1] = {
      text = f.rel,
      display = f.rel,
      data = { path = f.path, rel = f.rel, aliases = aliases },
    }
  end
  return root, items
end

return M

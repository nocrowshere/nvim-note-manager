-- Picker source: every markdown file in the project.
local git = require("note-manager.git")
local metadata = require("note-manager.metadata")
local tags = require("note-manager.tags")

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
  local search_tags = config.search_tags
  local alias_keys = config.alias_keys or { "aliases", "alias" }
  local tag_keys = config.tag_keys or { "tags", "tag" }
  local max_lines = config.frontmatter_max_lines or 60
  local read_metadata = search_aliases or search_tags

  local items = {}
  for _, f in ipairs(files) do
    local aliases, note_tags = {}, {}
    if read_metadata then
      local meta = metadata.read(f.path, {
        alias_keys = alias_keys,
        tag_keys = tag_keys,
        max_lines = max_lines,
      })
      if search_aliases then
        aliases = meta.aliases
      end
      if search_tags then
        local seen = {}
        for _, tag in ipairs(meta.tags) do
          local normalized = tags.normalize(tag)
          if normalized ~= "" and not seen[normalized] then
            seen[normalized] = true
            note_tags[#note_tags + 1] = normalized
          end
        end
      end
    end
    items[#items + 1] = {
      text = f.rel,
      display = f.rel,
      data = { path = f.path, rel = f.rel, aliases = aliases, tags = note_tags },
    }
  end
  return root, items
end

return M

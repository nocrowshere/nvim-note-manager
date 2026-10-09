-- Picker source: every markdown file in the project, with cached metadata.
local git = require("note-manager.git")
local metadata = require("note-manager.metadata")
local tags_mod = require("note-manager.tags")
local cache = require("note-manager.cache")

local M = {}

---Should this note be hidden from :NoteFind and link completion?
---Hidden when it lives in a `search_hide_dirs` folder or carries a
---`search_hide_tags` tag. Link resolution is unaffected.
---@param rel string vault-relative path
---@param tags string[]|nil
---@return boolean
function M.hidden(rel, tags)
  local config = require("note-manager.config").get()
  for _, dir in ipairs(config.search_hide_dirs or {}) do
    if dir ~= "" and (rel == dir or rel:sub(1, #dir + 1) == dir .. "/") then
      return true
    end
  end
  local hide = config.search_hide_tags or {}
  if #hide > 0 then
    for _, tag in ipairs(tags or {}) do
      for _, wanted in ipairs(hide) do
        if wanted ~= "" and tag:lower() == wanted:lower() then
          return true
        end
      end
    end
  end
  return false
end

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

  local data = cache.sync(root, files)

  local search_aliases = config.search_aliases
  local search_tags = config.search_tags
  local search_properties = config.search_properties
  local alias_keys = config.alias_keys or { "aliases", "alias" }
  local tag_keys = config.tag_keys or { "tags", "tag" }
  local max_lines = config.frontmatter_max_lines or 60
  local read_metadata = search_aliases or search_tags or search_properties
  local dirty = false

  -- Frontmatter pass (aliases/tags/properties).
  if read_metadata then
    for _, f in ipairs(files) do
      local entry = data.files[f.rel]
      if entry and entry.aliases == nil then
        local meta = metadata.read(f.path, {
          alias_keys = alias_keys,
          tag_keys = tag_keys,
          max_lines = max_lines,
        })
        entry.aliases = meta.aliases
        entry.tags = meta.tags
        entry.props = meta.properties
        dirty = true
      end
    end
  end

  -- Link-alias pass: display text of [[Target|Display]] links, inverted onto
  -- the target note so it becomes searchable.
  local link_alias_map = {}
  if config.search_link_aliases then
    local backlinks = require("note-manager.backlinks")
    for _, f in ipairs(files) do
      local entry = data.files[f.rel]
      if entry and entry.links == nil then
        entry.links = backlinks.scan_links(f.path)
        dirty = true
      end
    end

    local index = require("note-manager.index")
    local index_items = {}
    for _, f in ipairs(files) do
      local entry = data.files[f.rel]
      index_items[#index_items + 1] = {
        data = { path = f.path, rel = f.rel, aliases = entry.aliases or {} },
      }
    end
    link_alias_map = require("note-manager.link_aliases").build(files, data, index.build(index_items))
  end

  local items = {}
  for _, f in ipairs(files) do
    local entry = data.files[f.rel]

    local aliases = search_aliases and (entry.aliases or {}) or {}
    local note_tags = {}
    if search_tags then
      local seen = {}
      for _, tag in ipairs(entry.tags or {}) do
        local normalized = tags_mod.normalize(tag)
        if normalized ~= "" and not seen[normalized] then
          seen[normalized] = true
          note_tags[#note_tags + 1] = normalized
        end
      end
    end

    items[#items + 1] = {
      text = f.rel,
      display = f.rel,
      data = {
        path = f.path,
        rel = f.rel,
        aliases = aliases,
        tags = note_tags,
        props = search_properties and (entry.props or {}) or {},
        link_aliases = link_alias_map[f.path] or {},
      },
    }
  end

  if dirty then
    cache.save(root, data)
  end
  return root, items
end

return M

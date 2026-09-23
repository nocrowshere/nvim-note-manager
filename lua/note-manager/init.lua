-- note_manager: an Obsidian replacement for Neovim, built one feature at a time.
--
-- v0.1 exposes a git-aware, telescope-powered fuzzy Markdown file finder.
local M = {}

M.config = require("note-manager.config")

---Configure the plugin.
---@param opts table|nil
---@return table resolved options
function M.setup(opts)
  local config = M.config.setup(opts)
  require("note-manager.render").setup()
  require("note-manager.render").refresh()
  M._did_setup = true
  return config
end

local function ensure_setup()
  if not M._did_setup then
    M.setup({})
  end
end

---Print the frontmatter metadata parsed for a file (default: current buffer).
---@param path string|nil
---@return table { aliases = string[], tags = string[] }
function M.debug_metadata(path)
  path = path or vim.api.nvim_buf_get_name(0)
  if path == "" then
    vim.notify("note_manager: current buffer has no file", vim.log.levels.WARN)
    return { aliases = {}, tags = {} }
  end
  local config = M.config.get()
  local meta = require("note-manager.metadata").read(path, {
    alias_keys = config.alias_keys,
    tag_keys = config.tag_keys,
    max_lines = config.frontmatter_max_lines,
  })
  vim.notify(
    string.format("%s\naliases: %s\ntags: %s", path, vim.inspect(meta.aliases), vim.inspect(meta.tags))
  )
  return meta
end

---Register the plugin's user commands. Safe to call multiple times.
function M.register_commands()
  if vim.g.note_manager_commands_registered then
    return
  end
  vim.g.note_manager_commands_registered = true

  vim.api.nvim_create_user_command("NoteFind", function()
    require("note-manager").find_files()
  end, { desc = "Fuzzy find markdown files in the project" })

  vim.api.nvim_create_user_command("NoteMetadata", function()
    require("note-manager").debug_metadata()
  end, { desc = "Show the current note's frontmatter aliases and tags" })

  vim.api.nvim_create_user_command("NoteOpenLink", function(cmd)
    require("note-manager").open_link({
      target = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Open the [[wikilink]] under the cursor" })
end

---Fuzzy-find markdown files in the current project.
---@param opts table|nil { title, open_in, telescope }
function M.find_files(opts)
  ensure_setup()
  opts = opts or {}

  local root, items = require("note-manager.sources.files").get()
  return require("note-manager.telescope").find_files(root, items, opts)
end

---Open the [[wikilink]] under the cursor (or `opts.target`).
---@param opts table|nil { target, root, create_missing }
function M.open_link(opts)
  ensure_setup()
  return require("note-manager.links").follow(opts or {})
end

-- Register commands as soon as the module is required, so that a
-- module-only install (e.g. a symlink of just lua/note-manager)
-- still gets :NoteFind without plugin/ being on 'runtimepath'.
M.register_commands()
require("note-manager.render").setup()

return M

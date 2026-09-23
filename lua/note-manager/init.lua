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
  M._did_setup = true
  return config
end

local function ensure_setup()
  if not M._did_setup then
    M.setup({})
  end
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
end

---Fuzzy-find markdown files in the current project.
---@param opts table|nil { title, open_in, telescope }
function M.find_files(opts)
  ensure_setup()
  opts = opts or {}

  local root, items = require("note-manager.sources.files").get()
  return require("note-manager.telescope").find_files(root, items, opts)
end

-- Register commands as soon as the module is required, so that a
-- module-only install (e.g. a symlink of just lua/note-manager)
-- still gets :NoteFind without plugin/ being on 'runtimepath'.
M.register_commands()

return M

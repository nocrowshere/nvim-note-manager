-- Telescope integration: a git-aware Markdown file finder.
--
-- File discovery lives in sources/files.lua (tracked + uncommitted files,
-- honouring .gitignore); this module only presents the results with
-- telescope.nvim.
local M = {}

local function open(path, mode)
  local p = vim.fn.fnameescape(path)
  if mode == "split" then
    vim.cmd("split " .. p)
  elseif mode == "vsplit" then
    vim.cmd("vsplit " .. p)
  elseif mode == "tab" then
    vim.cmd("tabedit " .. p)
  else
    vim.cmd("edit " .. p)
  end
end

---Open the finder.
---@param root string project root (used as telescope cwd)
---@param items table[] items from sources/files.lua
---@param opts table|nil { title, open_in, telescope }
function M.find_files(root, items, opts)
  opts = opts or {}

  local ok, pickers = pcall(require, "telescope.pickers")
  if not ok then
    vim.notify(
      "note_manager: telescope.nvim is required for :NoteFind",
      vim.log.levels.ERROR
    )
    return
  end

  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  local config = require("note-manager.config").get()

  local function relative(path)
    if path:sub(1, #root + 1) == root .. "/" then
      return path:sub(#root + 2)
    end
    return path
  end

  local results = {}
  for _, item in ipairs(items) do
    results[#results + 1] = {
      path = item.data.path,
      rel = item.data.rel or relative(item.data.path),
      aliases = item.data.aliases or {},
    }
  end
  if #results == 0 then
    vim.notify("note_manager: no markdown files found", vim.log.levels.WARN)
    return
  end

  local telescope_opts = vim.tbl_deep_extend(
    "force",
    { cwd = root },
    config.telescope or {},
    opts.telescope or {}
  )
  local default_mode = opts.open_in or config.open_in or "edit"

  local function select_in(mode)
    return function(prompt_bufnr)
      local entry = action_state.get_selected_entry()
      actions.close(prompt_bufnr)
      if entry and entry.value then
        open(entry.value, mode)
      end
    end
  end

  pickers.new(telescope_opts, {
    prompt_title = opts.title or "Markdown Files",
    finder = finders.new_table({
      results = results,
      entry_maker = function(entry)
        local rel = entry.rel
        local aliases = entry.aliases or {}
        local ordinal = rel
        local display = rel
        if #aliases > 0 then
          -- Aliases become matchable; paths still rank first since they
          -- appear at the start of the ordinal.
          ordinal = rel .. " " .. table.concat(aliases, " ")
          if config.show_aliases then
            display = rel .. "   (" .. table.concat(aliases, ", ") .. ")"
          end
        end
        return {
          value = entry.path,
          path = entry.path,
          display = display,
          ordinal = ordinal,
          aliases = aliases,
        }
      end,
    }),
    sorter = conf.file_sorter(telescope_opts),
    previewer = conf.file_previewer(telescope_opts),
    attach_mappings = function(prompt_bufnr, map)
      actions.select_default:replace(select_in(default_mode))
      actions.select_horizontal:replace(select_in("split"))
      actions.select_vertical:replace(select_in("vsplit"))

      -- <C-h> / <C-t> scroll the preview (C-h down, C-t up). This also
      -- displaces telescope's default <C-t> "open in tab" mapping.
      local function bind(lhs, action)
        if map then
          map("i", lhs, action)
        else
          vim.keymap.set("i", lhs, action, {
            buffer = prompt_bufnr,
            nowait = true,
            silent = true,
          })
        end
      end
      bind("<C-h>", actions.preview_scrolling_down)
      bind("<C-t>", actions.preview_scrolling_up)

      return true
    end,
  }):find()
end

return M

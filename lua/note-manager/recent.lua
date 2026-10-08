-- Telescope picker for the frecency-ranked recently viewed/edited notes.
local M = {}

---Human-readable age of a timestamp.
local function age(ts)
  local d = os.time() - (ts or os.time())
  if d < 0 then
    d = 0
  end
  if d < 60 then
    return "now"
  elseif d < 3600 then
    return math.floor(d / 60) .. "m"
  elseif d < 86400 then
    return math.floor(d / 3600) .. "h"
  elseif d < 604800 then
    return math.floor(d / 86400) .. "d"
  elseif d < 2629746 then
    return math.floor(d / 604800) .. "w"
  end
  return math.floor(d / 2629746) .. "mo"
end

M.age = age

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

---Open the recent-notes picker.
---@param opts table|nil { root, limit, telescope }
function M.pick(opts)
  opts = opts or {}
  local history = require("note-manager.history")
  local config = require("note-manager.config").get()

  local root = opts.root or history.root_for(vim.api.nvim_get_current_buf())
  local entries = history.list(root, { limit = opts.limit })
  if #entries == 0 then
    vim.notify("note_manager: no note history yet", vim.log.levels.INFO)
    return
  end

  local ok, pickers = pcall(require, "telescope.pickers")
  if not ok then
    vim.notify("note_manager: telescope.nvim is required for :NoteRecent", vim.log.levels.ERROR)
    return
  end
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")

  local telescope_opts = opts.telescope or {}
  local sorter = (conf.generic_sorter or conf.file_sorter)(telescope_opts)
  local mode = config.open_in or "edit"

  pickers.new(telescope_opts, {
    prompt_title = "Recent Notes",
    finder = finders.new_table({
      results = entries,
      entry_maker = function(e)
        return {
          value = e,
          entry = e,
          ordinal = e.rel,
          display = string.format("%5.1f  %-4s  %s", e.score, age(e.last), e.rel),
          path = e.path,
          lnum = 1,
        }
      end,
    }),
    sorter = sorter,
    previewer = require("note-manager.preview").note_previewer(telescope_opts)
      or conf.file_previewer(telescope_opts),
    attach_mappings = function(prompt_bufnr)
      actions.select_default:replace(function()
        local sel = action_state.get_selected_entry()
        actions.close(prompt_bufnr)
        if sel and sel.entry then
          open(sel.entry.path, mode)
        end
      end)
      return true
    end,
  }):find()
end

return M

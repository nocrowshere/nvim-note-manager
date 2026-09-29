-- Telescope previewer that shows a note with its links rendered, using the
-- same conceal + highlight as the editor.
local M = {}

---@param opts table|nil telescope opts (unused, kept for symmetry)
---@return table|nil previewer (nil when telescope previewers are unavailable)
function M.note_previewer(opts)
  local ok, previewers = pcall(require, "telescope.previewers")
  if not ok then
    return nil
  end
  local conf = require("telescope.config").values
  local maker = conf.buffer_previewer_maker
  if not maker then
    return nil
  end

  return previewers.new_buffer_previewer({
    title = "Note Preview",
    get_buffer_by_name = function(_, entry)
      return entry.path or ""
    end,
    define_preview = function(self, entry)
      if not self.state then
        return
      end
      local path = entry.path
      if not path or path == "" then
        return
      end

      local win = self.state.winid
      if win and vim.api.nvim_win_is_valid(win) then
        vim.wo[win].conceallevel = math.max(vim.wo[win].conceallevel or 0, 2)
        vim.wo[win].concealcursor = "n"
      end

      maker(path, self.state.bufnr, {
        bufname = self.state.bufname,
        winid = win,
        callback = function(bufnr)
          if entry.lnum and entry.lnum > 0 then
            pcall(vim.api.nvim_win_set_cursor, win, { entry.lnum, 0 })
          end
          local config = require("note-manager.config").get()
          if config.render_links then
            pcall(require("note-manager.render").annotate, bufnr)
          end
        end,
      })
    end,
    teardown = function(self)
      if not self.state then
        return
      end
      local render = require("note-manager.render")
      if self.state.bufnr and vim.api.nvim_buf_is_valid(self.state.bufnr) then
        pcall(vim.api.nvim_buf_clear_namespace, self.state.bufnr, render.namespace(), 0, -1)
      end
    end,
  })
end

return M

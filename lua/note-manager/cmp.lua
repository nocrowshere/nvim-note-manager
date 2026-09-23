-- nvim-cmp source for [[wikilink]] completion.
--
-- Register it from your cmp config with:
--   require("cmp").register_source("note_manager",
--     require("note-manager.cmp").new())
-- (also done automatically by note_manager's setup when nvim-cmp is present).
local M = {}

local registered = false

function M.new()
  local source = {}

  function source:is_available()
    return vim.bo.filetype == "markdown"
  end

  function source:get_trigger_characters()
    return { "[", "#" }
  end

  function source:get_keyword_pattern()
    -- In the frontmatter, complete a single tag (no spaces) after `-`, `[` or
    -- `:`; elsewhere keep the space-tolerant link name/heading pattern.
    local ok, ctx = pcall(function()
      local complete = require("note-manager.complete")
      local bufnr = vim.api.nvim_get_current_buf()
      local pos = vim.api.nvim_win_get_cursor(0)
      return complete.context(bufnr, pos[1], pos[2])
    end)
    if ok and ctx and ctx.kind == "tag" then
      return [[\%([[:alnum:]_\-\/]\+\)]]
    end
    return [[\%([[:alnum:]_\-\/]\+\|[[:alnum:]_\-\/ ]\+\)]]
  end

  function source:complete(_, callback)
    local complete = require("note-manager.complete")
    local bufnr = vim.api.nvim_get_current_buf()
    local pos = vim.api.nvim_win_get_cursor(0)
    local ctx = complete.context(bufnr, pos[1], pos[2])
    local root = complete.root_for(bufnr)

    if not ctx or not root then
      callback({ items = {}, isIncomplete = false })
      return
    end

    local items = complete.filter(complete.entries(root, ctx, bufnr), ctx.base)
    local out = {}
    for _, item in ipairs(items) do
      out[#out + 1] = {
        label = item.word,
        insertText = item.word,
        filterText = item.word,
        detail = item.info,
        menu = item.menu,
      }
    end
    callback({ items = out, isIncomplete = false })
  end

  return source
end

---Register the source with nvim-cmp when it is installed.
---@return boolean
function M.register()
  if registered then
    return true
  end
  local ok, cmp = pcall(require, "cmp")
  if not ok or not cmp or not cmp.register_source then
    return false
  end
  pcall(cmp.register_source, "note_manager", M.new())
  registered = true
  return true
end

return M

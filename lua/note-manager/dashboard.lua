-- Render fenced `note-manager-recent` blocks as virtual lines.
--
-- The block stays real markdown (so the note is portable); the plugin hides the
-- fences and draws the frecency list underneath as display-only virtual lines.
local M = {}

local ns = vim.api.nvim_create_namespace("note_manager_dashboard")
local augroup
local pending = {}

function M.namespace()
  return ns
end

local function config()
  return require("note-manager.config").get()
end

local function is_markdown(bufnr)
  return vim.bo[bufnr].filetype == "markdown"
end

local function marker_pattern()
  return "^%s*```%s*" .. vim.pesc(config().recent_block_marker or "note-manager-recent") .. "%s*$"
end

local function conceal(bufnr, row, line)
  if #line > 0 then
    pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row, 0, {
      end_col = #line,
      conceal = "",
      priority = 150,
    })
  end
end

local function entry_lines(entries)
  local recent = require("note-manager.recent")
  local out = {}
  for i, e in ipairs(entries) do
    local name = vim.fn.fnamemodify(e.rel, ":t:r")
    out[#out + 1] = {
      { string.format("%2d. ", i), "Comment" },
      { name, "NoteManagerLink" },
      { "  " .. e.rel, "Comment" },
      { "   " .. recent.age(e.last), "Comment" },
    }
  end
  return out
end

---Render (or clear) the dashboard blocks in a buffer.
---@param bufnr integer|nil
function M.render(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

  local cfg = config()
  if not cfg.dashboards or not is_markdown(bufnr) then
    return
  end
  if vim.api.nvim_buf_get_name(bufnr) == "" then
    return
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local pattern = marker_pattern()
  local close_pattern = "^%s*```%s*$"

  local history = require("note-manager.history")
  local entries = history.list(history.root_for(bufnr), { limit = cfg.recent_block_limit or 20 })
  local virt = entry_lines(entries)

  for i, line in ipairs(lines) do
    if line:match(pattern) then
      local close
      for j = i + 1, #lines do
        if lines[j]:match(close_pattern) then
          close = j
          break
        end
      end

      -- Hide the whole block.
      conceal(bufnr, i - 1, line)
      if close then
        for j = i + 1, close do
          conceal(bufnr, j - 1, lines[j])
        end
      end

      -- Draw the list below the opening fence.
      pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, i - 1, 0, {
        virt_lines = virt,
        virt_lines_above = false,
        priority = 200,
      })
    end
  end
end

local function schedule(bufnr)
  if pending[bufnr] then
    return
  end
  pending[bufnr] = true
  vim.schedule(function()
    pending[bufnr] = nil
    if vim.api.nvim_buf_is_valid(bufnr) then
      M.render(bufnr)
    end
  end)
end

---Re-render every loaded markdown buffer.
function M.refresh()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and is_markdown(bufnr) then
      M.render(bufnr)
    end
  end
end

---Install autocmds. Safe to call multiple times.
function M.setup()
  if augroup then
    return
  end
  augroup = vim.api.nvim_create_augroup("NoteManagerDashboard", { clear = true })

  vim.api.nvim_create_autocmd("FileType", {
    group = augroup,
    pattern = "markdown",
    callback = function(args)
      schedule(args.buf)
    end,
  })
  vim.api.nvim_create_autocmd(
    { "BufEnter", "BufWritePost", "TextChanged", "TextChangedI", "InsertLeave" },
    {
      group = augroup,
      callback = function(args)
        if is_markdown(args.buf) then
          schedule(args.buf)
        end
      end,
    }
  )
end

return M

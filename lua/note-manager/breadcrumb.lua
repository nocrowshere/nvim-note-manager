-- Breadcrumb of parent indexes (`#index` notes that link here), rendered as a
-- virtual line above the first line.
local M = {}

local ns = vim.api.nvim_create_namespace("note_manager_breadcrumb")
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

---Render (or clear) the breadcrumb for a buffer.
---@param bufnr integer|nil
function M.render(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

  local cfg = config()
  if not cfg.breadcrumbs or not is_markdown(bufnr) then
    return
  end

  local parents = require("note-manager.maps").parents_for_bufnr(bufnr)
  if #parents == 0 then
    return
  end

  local chunks = { { "↑ " .. (cfg.breadcrumb_label or "In:") .. " ", "Comment" } }
  for i, rel in ipairs(parents) do
    if i > 1 then
      chunks[#chunks + 1] = { " · ", "Comment" }
    end
    chunks[#chunks + 1] = { vim.fn.fnamemodify(rel, ":t:r"), "NoteManagerLink" }
  end

  pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, 0, 0, {
    virt_lines = { chunks },
    virt_lines_above = true,
    priority = 200,
  })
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
  augroup = vim.api.nvim_create_augroup("NoteManagerBreadcrumb", { clear = true })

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

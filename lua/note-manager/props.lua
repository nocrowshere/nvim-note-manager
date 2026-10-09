-- Conceal the review frontmatter keys (`due`/`interval`/`reps`).
local M = {}

local ns = vim.api.nvim_create_namespace("note_manager_props")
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

local function frontmatter(lines)
  if #lines == 0 then
    return nil
  end
  local first = lines[1]:gsub("^\r", "")
  if first:sub(1, 3) == "\239\187\191" then
    first = first:sub(4)
  end
  if vim.trim(first) ~= "---" then
    return nil
  end
  for i = 2, #lines do
    local line = lines[i]:gsub("\r$", "")
    if line == "---" or line == "..." then
      return 1, i
    end
  end
  return nil
end

---Conceal the review keys in a buffer.
---@param bufnr integer|nil
function M.render(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

  local cfg = config()
  if not cfg.hide_review_props or not is_markdown(bufnr) then
    return
  end

  local keys = {}
  for _, k in ipairs(cfg.review_prop_keys or { "due", "interval", "reps" }) do
    keys[k:lower()] = true
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local open, close = frontmatter(lines)
  if not open or not close then
    return
  end
  for i = open + 1, close - 1 do
    local key = lines[i]:match("^%s*([%w_%-%.]+)%s*:")
    if key and keys[key:lower()] and #lines[i] > 0 then
      pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, i - 1, 0, {
        end_col = #lines[i],
        conceal = "",
        priority = 150,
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
  augroup = vim.api.nvim_create_augroup("NoteManagerProps", { clear = true })

  vim.api.nvim_create_autocmd("FileType", {
    group = augroup,
    pattern = "markdown",
    callback = function(args)
      M.render(args.buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufEnter", {
    group = augroup,
    callback = function(args)
      if is_markdown(args.buf) then
        M.render(args.buf)
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "InsertLeave" }, {
    group = augroup,
    callback = function(args)
      if is_markdown(args.buf) then
        schedule(args.buf)
      end
    end,
  })
end

return M

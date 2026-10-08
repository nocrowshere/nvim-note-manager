-- Breadcrumb of parent indexes (`#index` notes that link here), rendered as a
-- virtual line. To dodge Neovim's "no virt_lines_above on line 1" limitation,
-- it is drawn just inside the frontmatter (after the opening `---`), or at the
-- bottom of the file when there is no frontmatter.
local M = {}

local ns = vim.api.nvim_create_namespace("note_manager_breadcrumb")
local augroup
local pending = {}
local last = {} -- bufnr -> key of the last rendered breadcrumb

function M.namespace()
  return ns
end

local function config()
  return require("note-manager.config").get()
end

local function is_markdown(bufnr)
  return vim.bo[bufnr].filetype == "markdown"
end

---1-based opening line of the frontmatter (`---` at line 1), or nil.
local function frontmatter_open(lines)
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
      return 1
    end
  end
  return nil
end

---Render (or clear) the breadcrumb for a buffer.
---@param bufnr integer|nil
function M.render(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  local cfg = config()
  if not cfg.breadcrumbs or not is_markdown(bufnr) then
    if last[bufnr] ~= nil then
      vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
      last[bufnr] = nil
    end
    return
  end

  local parents = require("note-manager.maps").parents_for_bufnr(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local open = frontmatter_open(lines)
  local row = open and (open - 1) or math.max(0, #lines - 1)
  local key = row .. ":" .. table.concat(parents, "|")

  if last[bufnr] == key then
    -- Nothing changed; only re-add if the extmark was lost (e.g. reload).
    if key == row .. ":" or #vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { limit = 1 }) > 0 then
      return
    end
  end
  last[bufnr] = key

  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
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

  pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row, 0, {
    virt_lines = { chunks },
    virt_lines_above = false,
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

  -- Synchronous on enter so it is present the moment the file opens.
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
  -- Debounced while editing (the frontmatter position can change).
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "InsertLeave" }, {
    group = augroup,
    callback = function(args)
      if is_markdown(args.buf) then
        schedule(args.buf)
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufDelete", {
    group = augroup,
    callback = function(args)
      last[args.buf] = nil
      pending[args.buf] = nil
    end,
  })
end

return M

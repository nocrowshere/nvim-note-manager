-- Render Obsidian-style [[wikilinks]] as their display text using extmark
-- conceal + highlight. Only vault notes are touched; the plugin does not
-- change 'conceallevel' (set it yourself, see the docs).
local links = require("note-manager.links")

local M = {}

local ns = vim.api.nvim_create_namespace("note_manager_links")
local augroup
local pending = {}

---@return integer
function M.namespace()
  return ns
end

local function is_markdown(bufnr)
  return vim.bo[bufnr].filetype == "markdown"
end

-- Cache directory -> git root (string) or false (not a repo).
local root_cache = {}
local function in_repo(dir)
  local cached = root_cache[dir]
  if cached ~= nil then
    return cached
  end
  local root = require("note-manager.git").root(dir)
  root_cache[dir] = root or false
  return root or false
end

---Is this buffer a note inside the vault/git project?
---@param bufnr integer|nil
---@return boolean
function M.is_vault_note(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not is_markdown(bufnr) then
    return false
  end
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    return false
  end
  local config = require("note-manager.config").get()
  local ext = path:match("%.([^.]+)$")
  if not ext then
    return false
  end
  local ok_ext = false
  for _, e in ipairs(config.extensions or { "md" }) do
    if ext:lower() == e:lower() then
      ok_ext = true
      break
    end
  end
  if not ok_ext then
    return false
  end
  return in_repo(vim.fn.fnamemodify(path, ":h")) ~= false
end

local function hidden_text()
  return require("note-manager.config").get().link_highlight or "NoteManagerLink"
end

---Add conceal + highlight extmarks for every wikilink in the buffer.
---@param bufnr integer|nil
function M.annotate(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

  local hl = hidden_text()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local in_fence = false

  for i, line in ipairs(lines) do
    local fence = line:match("^%s*([`~][`~][`~]+)")
    if fence then
      in_fence = not in_fence
    elseif not in_fence and line:find("[[", 1, true) then
      for _, link in ipairs(links.links_in_line(line)) do
        local g = links.visible_geometry(link)
        local row = i - 1

        -- Hide "[[target|" (and a leading "!" for embeds).
        if g.visible_start > g.conceal_start then
          pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row, g.conceal_start, {
            end_col = g.visible_start,
            conceal = "",
            priority = 150,
          })
        end
        -- Hide "]]".
        if g.end_col > g.visible_end then
          pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row, g.visible_end, {
            end_col = g.end_col,
            conceal = "",
            priority = 150,
          })
        end
        -- Style the visible text (display, or the target when there is none).
        if g.visible_end > g.visible_start then
          pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row, g.visible_start, {
            end_col = g.visible_end,
            hl_group = hl,
            priority = 200,
          })
        end
      end
    end
  end
end

---Render a buffer if rendering is enabled and it is a vault note.
---@param bufnr integer|nil
function M.render(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local config = require("note-manager.config").get()
  if not config.render_links or not M.is_vault_note(bufnr) then
    vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
    return
  end
  M.annotate(bufnr)
end

---Re-render every loaded markdown buffer.
function M.refresh()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and is_markdown(bufnr) then
      M.render(bufnr)
    end
  end
end

local function setup_highlights()
  local group = hidden_text()
  local target = "Underlined"
  if vim.fn.hlexists("@markup.link") == 1 then
    target = "@markup.link"
  end
  vim.api.nvim_set_hl(0, group, { link = target, default = true })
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

---Install autocmds and highlight groups. Safe to call multiple times.
function M.setup()
  if augroup then
    return
  end
  augroup = vim.api.nvim_create_augroup("NoteManagerRender", { clear = true })
  setup_highlights()

  vim.api.nvim_create_autocmd("FileType", {
    group = augroup,
    pattern = "markdown",
    callback = function(args)
      schedule(args.buf)
    end,
  })
  vim.api.nvim_create_autocmd(
    { "BufReadPost", "BufWritePost", "TextChanged", "TextChangedI", "InsertLeave" },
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

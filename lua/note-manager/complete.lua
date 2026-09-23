-- Wikilink completion: note names, aliases and headings inside [[...]].
--
-- Provides a Neovim `omnifunc` (for <C-x><C-o> and auto-popup) and the data
-- used by the nvim-cmp source in cmp.lua.
local M = {}

local TTL = 3000 -- ms the in-memory candidate cache stays fresh

local augroup
local root_cache = {} -- dir -> root
local vault_cache = {} -- root -> { time, names, index, files }

---Forget cached candidates (call after creating/renaming notes).
function M.invalidate()
  vault_cache = {}
end

local function root_for(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    return nil
  end
  local dir = vim.fn.fnamemodify(path, ":h")
  if root_cache[dir] then
    return root_cache[dir]
  end
  local root = require("note-manager.git").root(dir) or dir
  root_cache[dir] = root
  return root
end

M.root_for = root_for

---Detect the completion context at (row, col) — row 1-based, col 0-based.
---@return table|nil { kind = "name"|"heading", start = integer, base = string, target = string }
function M.context(bufnr, row, col)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local line = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1] or ""

  local start
  local i = 1
  while true do
    local s = line:find("[[", i, true)
    if not s or (s - 1) > col then
      break
    end
    start = s
    i = s + 1
  end
  if not start then
    return nil
  end

  local inside = line:sub(start + 2, col)
  if inside:find("]", 1, true) or inside:find("|", 1, true) then
    return nil
  end

  local hash = inside:find("#", 1, true)
  if hash then
    return {
      kind = "heading",
      start = start + 1 + hash, -- 0-based start of the heading text
      base = inside:sub(hash + 1),
      target = inside:sub(1, hash - 1),
    }
  end

  return {
    kind = "name",
    start = start + 1, -- 0-based start of the name
    base = inside,
    target = "",
  }
end

local function stem(path)
  return (path:gsub("%.[^%.]+$", ""))
end

local function build_cache(root)
  local index = require("note-manager.index")
  local _, files = require("note-manager.sources.files").get({ root = root })

  local counts = {}
  for _, item in ipairs(files) do
    local name = stem(item.data.rel:match("([^/]+)$") or item.data.rel)
    counts[name:lower()] = (counts[name:lower()] or 0) + 1
  end

  local names, seen = {}, {}
  for _, item in ipairs(files) do
    local rel = item.data.rel
    local name = stem(rel:match("([^/]+)$") or rel)
    local key = name:lower()
    if not seen[key] then
      seen[key] = true
      names[#names + 1] = { word = name, menu = "note", info = rel }
    end
    if (counts[key] or 0) > 1 then
      local qualified = stem(rel)
      if not seen[qualified:lower()] then
        seen[qualified:lower()] = true
        names[#names + 1] = { word = qualified, menu = "path", info = rel }
      end
    end
    for _, alias in ipairs(item.data.aliases or {}) do
      if not seen[alias:lower()] then
        seen[alias:lower()] = true
        names[#names + 1] = { word = alias, menu = "alias", info = rel }
      end
    end
  end
  table.sort(names, function(a, b)
    return a.word:lower() < b.word:lower()
  end)

  local cache = { time = vim.uv.now(), names = names, index = index.build(files), files = files }
  vault_cache[root] = cache
  return cache
end

local function cache_for(root)
  local cache = vault_cache[root]
  if cache and (vim.uv.now() - cache.time) < TTL then
    return cache
  end
  return build_cache(root)
end

local function headings_of(lines)
  local out = {}
  for _, line in ipairs(lines or {}) do
    local text = line:match("^#+%s*(.-)%s*#*%s*$")
    if text and text ~= "" then
      out[#out + 1] = text
    end
  end
  return out
end

---Completion entries for the current context.
---@return table[] items ({ word, menu, info })
function M.entries(root, ctx, bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local cache = cache_for(root)

  if ctx.kind == "heading" then
    local lines
    if ctx.target == "" then
      lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    else
      local dir = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ":h")
      local candidates = require("note-manager.index").resolve(cache.index, ctx.target, dir)
      if #candidates >= 1 then
        local ok, file_lines = pcall(vim.fn.readfile, candidates[1])
        lines = ok and file_lines or {}
      else
        lines = {}
      end
    end
    local items = {}
    for _, heading in ipairs(headings_of(lines)) do
      items[#items + 1] = { word = heading, menu = "heading" }
    end
    return items
  end

  return cache.names
end

---Filter `items` by a case-insensitive prefix.
function M.filter(items, base)
  if base == nil or base == "" then
    return items
  end
  local lower = base:lower()
  local out = {}
  for _, item in ipairs(items) do
    if item.word:lower():sub(1, #lower) == lower then
      out[#out + 1] = item
    end
  end
  return out
end

---Neovim omnifunc.
function M.omnifunc(findstart, base)
  local bufnr = vim.api.nvim_get_current_buf()
  local pos = vim.api.nvim_win_get_cursor(0)
  local ctx = M.context(bufnr, pos[1], pos[2])

  if findstart == 1 then
    return ctx and ctx.start or -2
  end
  if not ctx then
    return {}
  end
  local root = root_for(bufnr)
  if not root then
    return {}
  end
  return M.filter(M.entries(root, ctx, bufnr), base)
end

local last_base = {}

---Is nvim-cmp present AND actually using the note_manager source?
local function cmp_uses_note_manager()
  local ok, cmp = pcall(require, "cmp")
  if not ok or type(cmp) ~= "table" or not cmp.core then
    return false
  end
  local ok2, sources = pcall(function()
    return cmp.core:get_sources()
  end)
  if not ok2 or type(sources) ~= "table" then
    return false
  end
  for _, source in ipairs(sources) do
    if source.name == "note_manager" then
      return true
    end
  end
  return false
end

M._cmp_uses_note_manager = cmp_uses_note_manager

---Auto-popup while typing inside [[...]].
---Defers to nvim-cmp only when it is actually using the note_manager source;
---otherwise falls back to Neovim's built-in completion.
function M.auto_trigger()
  if not require("note-manager.config").get().link_completion then
    return
  end
  if cmp_uses_note_manager() then
    return
  end

  local bufnr = vim.api.nvim_get_current_buf()
  if vim.bo[bufnr].filetype ~= "markdown" then
    return
  end

  local pos = vim.api.nvim_win_get_cursor(0)
  local ctx = M.context(bufnr, pos[1], pos[2])
  if not ctx then
    last_base[bufnr] = nil
    return
  end
  if last_base[bufnr] == ctx.base then
    return
  end
  last_base[bufnr] = ctx.base

  local root = root_for(bufnr)
  if not root then
    return
  end

  vim.schedule(function()
    if vim.api.nvim_get_current_buf() ~= bufnr or vim.fn.pumvisible() == 1 then
      return
    end
    local matches = M.filter(M.entries(root, ctx, bufnr), ctx.base)
    if #matches > 0 then
      vim.fn.complete(ctx.start + 1, matches)
    end
  end)
end

---Manually trigger completion at the cursor (for a mapping).
function M.manual_trigger()
  local bufnr = vim.api.nvim_get_current_buf()
  local pos = vim.api.nvim_win_get_cursor(0)
  local ctx = M.context(bufnr, pos[1], pos[2])
  local root = root_for(bufnr)
  if not ctx or not root then
    return
  end
  vim.fn.complete(ctx.start + 1, M.filter(M.entries(root, ctx, bufnr), ctx.base))
end

---Install the omnifunc and autocmds. Safe to call multiple times.
function M.setup()
  if augroup then
    return
  end
  augroup = vim.api.nvim_create_augroup("NoteManagerComplete", { clear = true })

  _G.__note_manager_omnifunc = M.omnifunc

  vim.api.nvim_create_autocmd("FileType", {
    group = augroup,
    pattern = "markdown",
    callback = function(args)
      vim.bo[args.buf].omnifunc = "v:lua.__note_manager_omnifunc"
    end,
  })
  vim.api.nvim_create_autocmd("TextChangedI", {
    group = augroup,
    callback = M.auto_trigger,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = augroup,
    callback = function(args)
      if vim.bo[args.buf].filetype == "markdown" then
        M.invalidate()
      end
    end,
  })
end

return M

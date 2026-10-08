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

---Detect a `[[...]]` completion context at (row, col).
---@return table|nil { kind = "name"|"heading", start = integer, base = string, target = string }
local function link_context(bufnr, row, col)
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

M.link_context = link_context

---1-based `[first, last]` lines of the YAML frontmatter body, or nil.
local function frontmatter_range(lines)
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
      return 2, i - 1
    end
  end
  return nil
end

local function tag_key_set()
  local config = require("note-manager.config").get()
  local set = {}
  for _, key in ipairs(config.tag_keys or { "tags", "tag" }) do
    set[key:lower()] = true
  end
  return set
end

---Nearest top-level frontmatter key above `from` (down to `stop`).
local function enclosing_key(lines, from, stop)
  for i = from, stop, -1 do
    local key = lines[i]:match("^%s*([%w_%-%.]+)%s*:")
    if key then
      return key:lower()
    end
  end
  return nil
end

---Detect a tag completion context in the YAML frontmatter. Handles block list
---items (`- tag`), flow lists (`[a, b]`) and scalars (`tags: tag`).
---@return table|nil { kind = "tag", start = integer, base = string }
function M.tag_context(bufnr, row, col)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, 120, false)
  if row < 1 or row > #lines then
    return nil
  end
  local fm_first, fm_last = frontmatter_range(lines)
  if not fm_first or row < fm_first or row > fm_last then
    return nil
  end

  local keys = tag_key_set()
  local line = lines[row]

  -- Block list item: `  - tag`
  if line:match("^%s*%-") then
    local key = enclosing_key(lines, row - 1, fm_first)
    if key and keys[key] then
      local _, ve = line:find("^%s*%-%s*")
      if col >= ve then
        return { kind = "tag", start = ve, base = line:sub(ve + 1, col) }
      end
    end
    return nil
  end

  -- Key line: `tags: tag` or `tags: [a, b]`
  local key, rest = line:match("^%s*([%w_%-%.]+)%s*:%s*(.*)$")
  if key and keys[key:lower()] then
    local _, ve = line:find("^%s*[%w_%-%.]+%s*:%s*")
    if not ve or col < ve then
      return nil
    end
    local token_start = ve -- 0-based start of the value
    if rest:sub(1, 1) == "[" then
      -- Flow list: start after the last '[' or ',' before the cursor.
      local before = line:sub(1, col)
      for i = #before, 1, -1 do
        local c = before:sub(i, i)
        if c == "[" or c == "," then
          token_start = i
          break
        end
      end
    end
    while token_start < col and line:sub(token_start + 1, token_start + 1):match("%s") do
      token_start = token_start + 1
    end
    return { kind = "tag", start = token_start, base = line:sub(token_start + 1, col) }
  end

  return nil
end

---Detect the completion context at (row, col) — row 1-based, col 0-based.
---@return table|nil { kind = "name"|"heading"|"tag", start = integer, base = string, target = string }
function M.context(bufnr, row, col)
  return link_context(bufnr, row, col) or M.tag_context(bufnr, row, col)
end

local function stem(path)
  return (path:gsub("%.[^%.]+$", ""))
end

local function build_cache(root)
  local index = require("note-manager.index")
  local sources = require("note-manager.sources.files")
  local _, files = sources.get({ root = root })

  -- Notes hidden from search/completion (archived dirs / `relic` tag), while
  -- the index still covers every file so [[links]] keep resolving.
  local visible = {}
  for _, item in ipairs(files) do
    if not sources.hidden(item.data.rel, item.data.tags) then
      visible[#visible + 1] = item
    end
  end

  local counts = {}
  for _, item in ipairs(visible) do
    local name = stem(item.data.rel:match("([^/]+)$") or item.data.rel)
    counts[name:lower()] = (counts[name:lower()] or 0) + 1
  end

  local names, seen = {}, {}
  for _, item in ipairs(visible) do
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

  local tag_seen, tag_names = {}, {}
  for _, item in ipairs(visible) do
    for _, tag in ipairs(item.data.tags or {}) do
      if tag ~= "" and not tag_seen[tag] then
        tag_seen[tag] = true
        tag_names[#tag_names + 1] = tag
      end
    end
  end
  table.sort(tag_names)
  local tags = {}
  for _, tag in ipairs(tag_names) do
    tags[#tags + 1] = { word = tag, menu = "tag" }
  end

  local cache = {
    time = vim.uv.now(),
    names = names,
    tags = tags,
    index = index.build(files),
    files = files,
  }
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

  if ctx.kind == "tag" then
    if not require("note-manager.config").get().tag_completion then
      return {}
    end
    return cache.tags or {}
  end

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
        require("note-manager.maps").invalidate()
        require("note-manager.health").invalidate()
      end
    end,
  })
end

return M

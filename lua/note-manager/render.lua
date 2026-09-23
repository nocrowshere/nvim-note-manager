-- Render Obsidian-style [[wikilinks]] as their display text using extmark
-- conceal + highlight, and underline standard markdown links / bare URLs.
-- Only vault notes are touched; the plugin does not change 'conceallevel'.
local links = require("note-manager.links")
local ts = require("note-manager.ts")
local images = require("note-manager.images")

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

local function link_hl()
  return require("note-manager.config").get().link_highlight or "NoteManagerLink"
end

local function image_hl()
  return require("note-manager.config").get().image_highlight or "NoteManagerImage"
end

local function set_hl(bufnr, row, start_col, end_col, hl)
  if end_col > start_col then
    pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row, start_col, {
      end_col = end_col,
      hl_group = hl,
      priority = 200,
    })
  end
end

local function point_in(r, row, col)
  if row < r.sr or row > r.er then
    return false
  end
  if row == r.sr and col < r.sc then
    return false
  end
  if row == r.er and col >= r.ec then
    return false
  end
  return true
end

local function point_in_any(ranges, row, col)
  for _, r in ipairs(ranges or {}) do
    if point_in(r, row, col) then
      return true
    end
  end
  return false
end

local function before(a, b)
  if a.er < b.sr then
    return true
  end
  if a.er == b.sr and a.ec <= b.sc then
    return true
  end
  return false
end

local function ranges_overlap(a, b)
  return not (before(a, b) or before(b, a))
end

local function overlaps_any(ranges, r)
  for _, x in ipairs(ranges or {}) do
    if ranges_overlap(x, r) then
      return true
    end
  end
  return false
end

---Conceal + highlight one wikilink (`link.lnum` must be set).
local function render_wikilink(bufnr, link, hl)
  local g = links.visible_geometry(link)
  local row = (link.lnum or 1) - 1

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
  set_hl(bufnr, row, g.visible_start, g.visible_end, hl)
end

---Conceal an image embed (`![[img.png]]`) to just its file name, ignoring any
---Obsidian `|size` display. image.nvim draws the actual image over it.
local function render_image_embed(bufnr, link, hl)
  local row = (link.lnum or 1) - 1
  local start = math.max(0, link.start_col - 1) -- include the leading "!"
  local visible_start = link.content_start or (link.start_col + 2)
  local name = link.file_raw or link.file or ""
  local visible_end = visible_start + #name

  if visible_start > start then
    pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row, start, {
      end_col = visible_start,
      conceal = "",
      priority = 150,
    })
  end
  if link.end_col > visible_end then
    pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row, visible_end, {
      end_col = link.end_col,
      conceal = "",
      priority = 150,
    })
  end
  set_hl(bufnr, row, visible_start, visible_end, hl)
end

local function render_link(bufnr, link, hl)
  if link.is_embed and images.is_image(link.file or "") then
    render_image_embed(bufnr, link, image_hl())
  else
    render_wikilink(bufnr, link, hl)
  end
end

---Underline + colour `[text](url)` labels and bare URLs (regex fallback).
local function annotate_md_links_regex(bufnr, row, line, hl)
  local occupied = {}

  local init = 1
  while true do
    local s, e, label = line:find("%[([^%[%]]-)%]%(([^%)]-)%)", init)
    if not s then
      break
    end
    occupied[#occupied + 1] = { s, e }
    if label and #label > 0 then
      set_hl(bufnr, row, s, s + #label, hl)
    end
    init = e + 1
  end

  init = 1
  while true do
    local s, e = line:find("https?://%S+", init)
    if not s then
      break
    end
    local inside_md = false
    for _, span in ipairs(occupied) do
      if s >= span[1] and s <= span[2] then
        inside_md = true
        break
      end
    end
    if not inside_md then
      local trimmed = line:sub(s, e):gsub("[%)%]%.,;:!%?]+$", "")
      set_hl(bufnr, row, s - 1, s - 1 + #trimmed, hl)
    end
    init = e + 1
  end
end

---Regex-only rendering (used when treesitter is unavailable).
---@param bufnr integer
---@param lines string[]|nil
---@param hl string|nil
function M.annotate_regex(bufnr, lines, hl)
  lines = lines or vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  hl = hl or link_hl()

  local in_fence = false
  for i, line in ipairs(lines) do
    local fence = line:match("^%s*([`~][`~][`~]+)")
    if fence then
      in_fence = not in_fence
    elseif not in_fence then
      local row = i - 1
      if line:find("[[", 1, true) then
        for _, link in ipairs(links.links_in_line(line)) do
          link.lnum = i
          render_link(bufnr, link, hl)
        end
      end
      if line:find("](", 1, true) or line:find("http", 1, true) then
        annotate_md_links_regex(bufnr, row, line, hl)
      end
    end
  end
end

---Treesitter-accurate rendering.
---@param bufnr integer
---@param lines string[]
---@param hl string
---@param data table from ts.collect
local function annotate_ts(bufnr, lines, hl, data)
  -- Wikilinks (skipping any that fall inside code).
  local wikilinks = {}
  for i, line in ipairs(lines) do
    if line:find("[[", 1, true) then
      for _, link in ipairs(links.links_in_line(line)) do
        local row = i - 1
        if not point_in_any(data.code, row, link.start_col) then
          link.lnum = i
          wikilinks[#wikilinks + 1] = {
            sr = row,
            sc = link.start_col,
            er = row,
            ec = link.end_col,
            link = link,
          }
        end
      end
    end
  end
  for _, w in ipairs(wikilinks) do
    render_link(bufnr, w.link, hl)
  end

  -- Standard markdown link labels.
  for _, r in ipairs(data.labels) do
    if not point_in_any(data.code, r.sr, r.sc) and not overlaps_any(wikilinks, r) then
      if r.sr == r.er then
        set_hl(bufnr, r.sr, r.sc, r.ec, hl)
      end
    end
  end

  -- Autolinks like <https://...>.
  for _, r in ipairs(data.uris) do
    if not point_in_any(data.code, r.sr, r.sc) and r.sr == r.er then
      set_hl(bufnr, r.sr, r.sc, r.ec, hl)
    end
  end

  -- Bare URLs (not parsed by treesitter).
  for i, line in ipairs(lines) do
    local row = i - 1
    local init = 1
    while true do
      local s, e = line:find("https?://%S+", init)
      if not s then
        break
      end
      local col = s - 1
      local span = { sr = row, sc = col, er = row, ec = e }
      if
        not point_in_any(data.code, row, col)
        and not point_in_any(data.dests, row, col)
        and not point_in_any(data.uris, row, col)
        and not overlaps_any(wikilinks, span)
      then
        local trimmed = line:sub(s, e):gsub("[%)%]%.,;:!%?]+$", "")
        set_hl(bufnr, row, col, col + #trimmed, hl)
      end
      init = e + 1
    end
  end
end

---Add conceal + highlight extmarks for links in the buffer.
---@param bufnr integer|nil
function M.annotate(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

  local hl = link_hl()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local data = ts.collect(bufnr)
  if data then
    annotate_ts(bufnr, lines, hl, data)
  else
    M.annotate_regex(bufnr, lines, hl)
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

local function resolve_hl(name)
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  if ok then
    return hl
  end
  return nil
end

local function setup_highlights()
  local group = link_hl()
  local def = { underline = true, default = true }

  -- Borrow a link colour from the colourscheme, but always keep the underline.
  for _, name in ipairs({ "@markup.link.url", "@markup.link", "Underlined" }) do
    local hl = resolve_hl(name)
    if hl and hl.fg then
      def.fg = hl.fg
      break
    end
  end

  vim.api.nvim_set_hl(0, group, def)

  local img_group = image_hl()
  if img_group ~= group then
    local img_def = { default = true }
    for _, name in ipairs({ "@markup.link", "Special" }) do
      local hl = resolve_hl(name)
      if hl and hl.fg then
        img_def.fg = hl.fg
        break
      end
    end
    vim.api.nvim_set_hl(0, img_group, img_def)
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

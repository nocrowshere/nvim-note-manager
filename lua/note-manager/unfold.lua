-- Unfold a linked note back into the current file as a heading section.
-- The inverse of extract.lua: the source note is removed (moved back in).
local M = {}

local headings = require("note-manager.headings")

---1-based line of the frontmatter's closing delimiter, or nil.
local function frontmatter_end(lines)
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
      return i
    end
  end
  return nil
end

---Level a link unfolds to: its heading's level, or enclosing heading + 1.
local function link_level(bufnr, link)
  local lnum = link.lnum or vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1] or ""

  local level, text = headings.info(line)
  if level and text == link.raw then
    return level
  end

  local above = vim.api.nvim_buf_get_lines(bufnr, 0, lnum - 1, false)
  for i = #above, 1, -1 do
    local enclosing = headings.info(above[i])
    if enclosing then
      return enclosing + 1
    end
  end
  return 2
end

---Heading text for the unfolded section: the link's display text, the note's
---own `#` title, or the file stem.
local function header_text(link, lines, stem)
  if link.display and link.display ~= "" then
    return link.display
  end
  for _, line in ipairs(lines) do
    local level, text = headings.info(line)
    if level == 1 and text and text ~= "" then
      return text
    end
  end
  return stem
end

---The heading that follows `{{content}}` in the configured template (the
---section that marks the end of the body), or nil.
local function template_tail(root, from_dir)
  local text = require("note-manager.template").load(root, nil, from_dir)
  if not text then
    return nil
  end
  local lines = vim.split(text, "\n", { plain = true })

  local marker
  for i, line in ipairs(lines) do
    if line:match("{{%s*content%s*}}") then
      marker = i
      break
    end
  end
  if not marker then
    return nil
  end

  for i = marker + 1, #lines do
    local _, tail = headings.info(lines[i])
    if tail and tail ~= "" then
      return tail
    end
  end
  return nil
end

---The content to unfold: the template's `{{content}}` region when the note
---follows the template shape, otherwise the whole body (minus frontmatter).
local function note_content(lines, tail_text)
  local closing = frontmatter_end(lines)
  local body = vim.list_slice(lines, closing and (closing + 1) or 1, #lines)

  local marker
  for i, line in ipairs(body) do
    if line:match("{{%s*content%s*}}") then
      marker = i
      break
    end
  end

  local title
  for i, line in ipairs(body) do
    if headings.info(line) then
      title = i
      break
    end
  end

  local function find_tail(from)
    if not tail_text then
      return nil
    end
    for i = from, #body do
      local _, text = headings.info(body[i])
      if text == tail_text then
        return i
      end
    end
    return nil
  end

  local s, e
  if marker then
    s = marker + 1
    local tail = find_tail(marker + 1)
    e = tail and (tail - 1) or #body
  else
    local tail = title and find_tail(title + 1)
    if tail then
      s = title + 1
      e = tail - 1
    else
      s, e = 1, #body
    end
  end

  while s <= e and vim.trim(body[s]) == "" do
    s = s + 1
  end
  while e >= s and vim.trim(body[e]) == "" do
    e = e - 1
  end
  if s > e then
    return {}
  end
  return vim.list_slice(body, s, e)
end

---Replace the link with `LEVEL header` plus the (already re-levelled) body.
local function insert_section(bufnr, link, level, header, body)
  local lnum = link.lnum or vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1] or ""
  local llevel, ltext = headings.info(line)

  if llevel and ltext == link.raw then
    -- Whole heading line: `## [[Note]]` -> `## Header` + body.
    local new = { string.rep("#", level) .. " " .. header }
    if #body > 0 then
      new[#new + 1] = ""
      for _, l in ipairs(body) do
        new[#new + 1] = l
      end
    end
    vim.api.nvim_buf_set_lines(bufnr, lnum - 1, lnum, false, new)
    return
  end

  -- Inline link: replace the link text, then add the body below the line.
  vim.api.nvim_buf_set_text(bufnr, lnum - 1, link.start_col, lnum - 1, link.end_col, { header })
  if #body > 0 then
    local new = { "" }
    for _, l in ipairs(body) do
      new[#new + 1] = l
    end
    vim.api.nvim_buf_set_lines(bufnr, lnum, lnum, false, new)
  end
end

local function buffer_for(path)
  local target = vim.fn.fnamemodify(path, ":p")
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(b)
    if name ~= "" and vim.fn.fnamemodify(name, ":p") == target then
      return b
    end
  end
  return nil
end

---Remove the source note and any buffer showing it.
local function delete_note(path)
  local bufnr = buffer_for(path)
  if bufnr then
    if bufnr == vim.api.nvim_get_current_buf() then
      vim.notify("note_manager: source note is open; not deleted", vim.log.levels.WARN)
      return
    end
    pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
  end
  pcall(vim.fn.delete, path)
end

---Unfold the link under the cursor into the current buffer, then delete the
---linked note.
---@param opts table|nil { root, bufnr, link }
---@return boolean
function M.unfold(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local links = require("note-manager.links")

  local link = opts.link or links.link_at_cursor(bufnr)
  if not link then
    vim.notify("note_manager: no [[link]] under the cursor", vim.log.levels.WARN)
    return false
  end
  if link.file == "" then
    vim.notify("note_manager: cannot unfold a same-file link", vim.log.levels.WARN)
    return false
  end

  local ctx = links.context(bufnr, opts.root)
  local index = require("note-manager.index")
  local candidates = index.resolve(ctx.index, link.file, ctx.current_dir)
  if #candidates == 0 then
    vim.notify(("note_manager: no note found for [[%s]]"):format(link.file), vim.log.levels.WARN)
    return false
  end

  local function perform(path)
    local ok, lines = pcall(vim.fn.readfile, path)
    if not ok then
      vim.notify("note_manager: could not read " .. path, vim.log.levels.ERROR)
      return false
    end

    local level = link_level(bufnr, link)
    local stem = (path:match("([^/]+)$") or path):gsub("%.[^%.]+$", "")
    local header = header_text(link, lines, stem)
    local tail = template_tail(ctx.root, vim.fn.fnamemodify(path, ":h"))
    local body = note_content(lines, tail)

    local shift = level - 1
    for i, line in ipairs(body) do
      body[i] = headings.shift(line, shift)
    end

    insert_section(bufnr, link, level, header, body)
    delete_note(path)
    require("note-manager.complete").invalidate()
    vim.notify(("note_manager: unfolded %s"):format(header))
    return true
  end

  if #candidates == 1 then
    return perform(candidates[1])
  end
  vim.ui.select(candidates, {
    prompt = "Unfold which note?",
    format_item = function(path)
      return vim.fn.fnamemodify(path, ":.")
    end,
  }, function(choice)
    if choice then
      perform(choice)
    end
  end)
  return true
end

return M

-- Extract a heading section or a visual selection into its own note.
local M = {}

local function heading_info(line)
  local hashes, text = line:match("^(#+)%s*(.-)%s*#*%s*$")
  if not hashes then
    return nil
  end
  return #hashes, text
end

---Heading at or above `row` (1-based).
local function heading_at_or_above(lines, row)
  for i = row, 1, -1 do
    local level, text = heading_info(lines[i])
    if level then
      return i, level, text
    end
  end
  return nil
end

---Non-blank range `[s, e]` of a heading's section body (exclusive of the
---heading), up to the next heading of the same or higher level.
---@return integer s
---@return integer e (s > e when the section has no body)
local function section_range(lines, hrow, level)
  local last = hrow
  for i = hrow + 1, #lines do
    local lvl = heading_info(lines[i])
    if lvl and lvl <= level then
      break
    end
    last = i
  end
  local s, e = hrow + 1, last
  while s <= e and vim.trim(lines[s]) == "" do
    s = s + 1
  end
  while e >= s and vim.trim(lines[e]) == "" do
    e = e - 1
  end
  return s, e
end

local function sanitize(name)
  name = name:gsub("[/\\:*?\"<>|]", "-"):gsub("%s+", " ")
  return vim.trim(name)
end

---Extract the heading section at/above the cursor into `<stem> - <heading>.md`.
---@return boolean
function M.header(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    vim.notify("note_manager: no file to extract from", vim.log.levels.WARN)
    return false
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local hrow, level, text = heading_at_or_above(lines, row)
  if not hrow then
    vim.notify("note_manager: no heading to extract", vim.log.levels.WARN)
    return false
  end

  local stem = (vim.fn.fnamemodify(path, ":t")):gsub("%.[^%.]+$", "")
  local new_name = sanitize(stem .. " - " .. text)
  local s, e = section_range(lines, hrow, level)
  local content = ""
  if e >= s then
    -- The extracted heading becomes the note title (level 1), so re-level the
    -- body's headings by the same amount: L -> L - (level - 1).
    local shift = level - 1
    local body = vim.list_slice(lines, s, e)
    for i, line in ipairs(body) do
      body[i] = line:gsub("^(#+)%s", function(hashes)
        return string.rep("#", math.max(1, #hashes - shift)) .. " "
      end)
    end
    content = table.concat(body, "\n")
  end

  -- Do not switch buffers; the extracted note is written but not opened.
  local created = require("note-manager.notes").create({
    name = new_name,
    content = content,
    open = false,
  })
  if not created then
    return false
  end

  -- `## Header` -> `## [[Parent - Header|Header]]`, dropping the section body.
  local link = ("%s [[%s|%s]]"):format(string.rep("#", level), new_name, text)
  local rem_end = (e >= hrow + 1) and e or hrow
  vim.api.nvim_buf_set_lines(bufnr, hrow - 1, rem_end, false, { link })
  return true
end

---Extract the visual selection into a new note named `name`.
---@param name string
---@param sel table|nil { text, l1, c1, l2, c2 } (defaults to the last selection)
---@return boolean
function M.selection(name, sel)
  name = vim.trim(name or "")
  if name == "" then
    return false
  end

  local linkify = require("note-manager.linkify")
  local bufnr = vim.api.nvim_get_current_buf()
  sel = sel or linkify.get_visual()
  if not sel then
    vim.notify("note_manager: could not read the selection", vim.log.levels.WARN)
    return false
  end

  -- Do not switch buffers; the extracted note is written but not opened.
  local created = require("note-manager.notes").create({
    name = name,
    content = sel.text,
    open = false,
  })
  if not created then
    return false
  end

  linkify.replace_visual(bufnr, sel, "[[" .. name .. "]]")
  return true
end

return M

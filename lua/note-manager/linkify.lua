-- Turn a visual selection (or the word under the cursor) into a [[wikilink]],
-- and helpers for reading/replacing the last visual selection.
local M = {}

---Build a wikilink from arbitrary text (trimmed, whitespace collapsed).
---@param text string
---@param opts table|nil { embed = boolean }
---@return string|nil
function M.link_for(text, opts)
  local cleaned = vim.trim(text or ""):gsub("%s+", " ")
  if cleaned == "" then
    return nil
  end
  local prefix = (opts and opts.embed) and "!" or ""
  return prefix .. "[[" .. cleaned .. "]]"
end

---Replace a buffer range (0-based cols, end exclusive) with `text`.
function M.replace_text(bufnr, l1, c1, l2, c2, text)
  vim.api.nvim_buf_set_text(bufnr, l1, c1, l2, c2, { text })
end

local function clamp_col(bufnr, row, col)
  local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
  return math.max(0, math.min(col, #line))
end

---Read the last visual selection.
---@return table|nil { text, l1, c1, l2, c2 }
function M.get_visual()
  local pos1 = vim.fn.getpos("'<")
  local pos2 = vim.fn.getpos("'>")
  local mode = vim.fn.visualmode()
  local ok, region = pcall(vim.fn.getregion, pos1, pos2, { type = mode })
  if not ok or type(region) ~= "table" then
    return nil
  end

  local startp, endp = pos1, pos2
  local okp, rpos = pcall(vim.fn.getregionpos, pos1, pos2, { type = mode })
  if okp and type(rpos) == "table" and rpos[1] then
    startp = rpos[1][1]
    endp = rpos[#rpos][2]
  end

  return {
    text = table.concat(region, "\n"),
    l1 = startp[2] - 1,
    c1 = startp[3] - 1,
    l2 = endp[2] - 1,
    c2 = endp[3],
  }
end

---Replace a visual selection (from M.get_visual) with `text`.
function M.replace_visual(bufnr, sel, text)
  local c1 = clamp_col(bufnr, sel.l1, sel.c1)
  local c2 = clamp_col(bufnr, sel.l2, sel.c2)
  M.replace_text(bufnr, sel.l1, c1, sel.l2, c2, text)
end

---Replace the current visual selection with a link (when `visual`), else link
---the word under the cursor.
---@param visual boolean
---@return boolean
function M.create(visual)
  local bufnr = vim.api.nvim_get_current_buf()

  if visual then
    local sel = M.get_visual()
    if not sel then
      vim.notify("note_manager: could not read the selection", vim.log.levels.WARN)
      return false
    end
    local link = M.link_for(sel.text)
    if not link then
      return false
    end
    M.replace_visual(bufnr, sel, link)
    return true
  end

  -- Normal mode: link the word under the cursor.
  local pos = vim.api.nvim_win_get_cursor(0)
  local row = pos[1] - 1
  local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
  local function isword(i)
    local ch = line:sub(i + 1, i + 1)
    return ch ~= "" and ch:match("[%w_]") ~= nil
  end
  local s = pos[2]
  while s > 0 and isword(s - 1) do
    s = s - 1
  end
  local e = pos[2]
  while e < #line and isword(e) do
    e = e + 1
  end
  local link = M.link_for(line:sub(s + 1, e))
  if not link then
    return false
  end
  M.replace_text(bufnr, row, s, row, e, link)
  return true
end

return M

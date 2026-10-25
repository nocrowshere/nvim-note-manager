-- Kanban boards stored as plain markdown:
--   ## Column
--   - [ ] card #e|#h
--       - [ ] subtask
-- Everything before the first column heading (frontmatter, title, back-link)
-- is preserved when the board is rewritten.
local M = {}

-- The open floating board (nil when closed).
local ui = nil
-- The open subtask popup (nil when closed).
local sub = nil

local function config()
  return require("note-manager.config").get()
end

local function tag()
  return config().kanban_tag or "kanban"
end

local function is_kanban(t)
  local tags = require("note-manager.tags")
  return tags.normalize(t) == tags.normalize(tag())
end

local function columns()
  return config().kanban_columns or { "Backlog", "Todo", "Doing", "Waiting", "Done" }
end

local function heading_prefix()
  return string.rep("#", config().kanban_heading_level or 2)
end

local function stem(path)
  return (path:gsub("%.[^%.]+$", ""))
end

local function basename(path)
  return path:match("([^/]+)$") or path
end

local function sanitize(name)
  return vim.trim((name:gsub("[/\\:*?\"<>|]", "-"):gsub("%s+", " ")))
end

---Display text of a card: [[Target|Display]] -> Display, [[Target]] -> Target.
local function display_text(text)
  local t = text:gsub("%[%[([^%]|]+)|([^%]]+)%]%]", "%2")
  t = t:gsub("%[%[([^%]]+)%]%]", "%1")
  return t
end

-- Effort/priority tags: #p, #e, #h and their two-letter combinations.
local VALID_TAGS = {
  p = true,
  e = true,
  h = true,
  pe = true,
  ph = true,
  ep = true,
  hp = true,
}

---Find whitespace-delimited tags in `text`; returns { token, start } entries.
---`start` is the 1-based byte index of the '#' in `text`.
local function scan_tags(text)
  local padded = " " .. text .. " "
  local out = {}
  local i = 1
  while true do
    local s = padded:find("#", i, true)
    if not s then
      break
    end
    if padded:sub(s - 1, s - 1):match("%s") then
      local token = padded:match("^([peh]+)", s + 1)
      if token then
        local after = padded:sub(s + 1 + #token, s + 1 + #token)
        if after:match("%s") then
          local t = token:lower()
          if VALID_TAGS[t] then
            out[#out + 1] = { token = t, start = s - 1 }
          end
        end
      end
    end
    i = s + 1
  end
  return out
end

---Flags present in a text: { p = bool, e = bool, h = bool }.
local function flags(text)
  local f = { p = false, e = false, h = false }
  for _, tag in ipairs(scan_tags(text)) do
    for ch in tag.token:gmatch(".") do
      f[ch] = true
    end
  end
  return f
end

local function has_flag(text, flag)
  return flags(text)[flag]
end

---Remove board tags (#p/#e/#h and combinations) from a display text.
local function board_view_text(text)
  local tags = scan_tags(text)
  if #tags == 0 then
    return text
  end
  local out = {}
  local pos = 1
  for _, tag in ipairs(tags) do
    if tag.start > pos then
      out[#out + 1] = text:sub(pos, tag.start - 1)
    end
    pos = tag.start + 1 + #tag.token
  end
  if pos <= #text then
    out[#out + 1] = text:sub(pos)
  end
  return vim.trim(table.concat(out):gsub("%s+", " "))
end

---Stable priority partition: #p cards first, original order preserved.
local function sort_cards(cards)
  local priority, rest = {}, {}
  for _, card in ipairs(cards) do
    if has_flag(display_text(card.text), "p") then
      priority[#priority + 1] = card
    else
      rest[#rest + 1] = card
    end
  end
  local out = {}
  for _, card in ipairs(priority) do
    out[#out + 1] = card
  end
  for _, card in ipairs(rest) do
    out[#out + 1] = card
  end
  return out
end

local function notify(msg, level)
  vim.notify("note_manager: " .. msg, level or vim.log.levels.INFO)
end

local function invalidate()
  require("note-manager.complete").invalidate()
  require("note-manager.maps").invalidate()
  require("note-manager.health").invalidate()
  require("note-manager.tasks").invalidate()
end

local function save(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].modified then
    vim.api.nvim_buf_call(bufnr, function()
      pcall(vim.cmd, "silent write")
    end)
  end
end

---A fresh set of empty columns from config.
---@return table[]
function M.empty_columns()
  local out = {}
  for _, name in ipairs(columns()) do
    out[#out + 1] = { name = name, cards = {}, extra = {} }
  end
  return out
end

---Parse board lines into a model.
---@param lines string[]
---@return table { title, prelude, columns }
function M.parse(lines)
  local hashes = heading_prefix()
  local model = { title = "", prelude = {}, columns = {} }

  local first_col
  for i, line in ipairs(lines) do
    if line:match("^" .. hashes .. "%s+") then
      first_col = i
      break
    end
  end
  if not first_col then
    model.prelude = lines
    return model
  end

  model.prelude = vim.list_slice(lines, 1, first_col - 1)
  local current
  for i = first_col, #lines do
    local line = lines[i]
    local name = line:match("^" .. hashes .. "%s+(.-)%s*$")
    if name then
      current = { name = name, cards = {}, extra = {} }
      model.columns[#model.columns + 1] = current
    elseif current then
      local indent, mark, text = line:match("^(%s*)%-%s*%[([ xX]?)%]%s*(.*)$")
      if indent and #indent == 0 then
        current.cards[#current.cards + 1] = {
          text = text,
          done = mark:lower() == "x",
          subtasks = {},
          lnum = i,
        }
      elseif indent and #indent > 0 and #current.cards > 0 then
        local card = current.cards[#current.cards]
        card.subtasks[#card.subtasks + 1] = { text = text, done = mark:lower() == "x", lnum = i }
      elseif vim.trim(line) ~= "" then
        current.extra[#current.extra + 1] = line
      end
    end
  end

  for _, line in ipairs(model.prelude) do
    local title = line:match("^#%s+(.-)%s*$")
    if title then
      model.title = title
      break
    end
  end
  return model
end

---Format a model back to lines.
---@param model table
---@return string[]
function M.format(model)
  local hashes = heading_prefix()
  local out = {}
  for _, line in ipairs(model.prelude or {}) do
    out[#out + 1] = line
  end
  for _, col in ipairs(model.columns or {}) do
    out[#out + 1] = hashes .. " " .. col.name
    for _, card in ipairs(col.cards or {}) do
      out[#out + 1] = "- [" .. (card.done and "x" or " ") .. "] " .. card.text
      for _, step in ipairs(card.subtasks or {}) do
        out[#out + 1] = "    - [" .. (step.done and "x" or " ") .. "] " .. step.text
      end
    end
    for _, line in ipairs(col.extra or {}) do
      out[#out + 1] = line
    end
    out[#out + 1] = ""
  end
  while #out > 0 and out[#out] == "" do
    out[#out] = nil
  end
  return out
end

---Write a board model to disk.
---@param path string
---@param model table
function M.write(path, model)
  M.normalize(model)
  local dir = vim.fn.fnamemodify(path, ":h")
  if dir ~= "" and vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, "p")
  end
  if vim.fn.writefile(M.format(model), path) ~= 0 then
    notify("could not write " .. basename(path), vim.log.levels.WARN)
    return false
  end
  invalidate()
  return true
end

---Put priority (#p) cards at the top of each column, preserving order.
---@param model table
---@return table
function M.normalize(model)
  for _, col in ipairs(model.columns or {}) do
    col.cards = sort_cards(col.cards or {})
  end
  return model
end

---Add a card to a column; returns its row (after priority sorting).
---@param model table
---@param col integer
---@param text string
---@return integer|nil
function M.add_card(model, col, text)
  local c = model.columns[col]
  if not c then
    return nil
  end
  local card = { text = vim.trim(text), done = false, subtasks = {} }
  c.cards[#c.cards + 1] = card
  c.cards = sort_cards(c.cards)
  for i, x in ipairs(c.cards) do
    if x == card then
      return i
    end
  end
  return #c.cards
end

---Delete a card; returns the clamped row.
---@param model table
---@param col integer
---@param row integer
---@return integer
function M.delete_card(model, col, row)
  local c = model.columns[col]
  if not c or not c.cards[row] then
    return row
  end
  table.remove(c.cards, row)
  return math.min(row, #c.cards)
end

---Set a card's text; returns its row after priority sorting.
---@param model table
---@param col integer
---@param row integer
---@param text string
---@return integer|nil
function M.edit_card(model, col, row, text)
  local c = model.columns[col]
  local card = c and c.cards[row]
  if not card then
    return nil
  end
  card.text = vim.trim(text)
  c.cards = sort_cards(c.cards)
  for i, x in ipairs(c.cards) do
    if x == card then
      return i
    end
  end
  return nil
end

---Toggle a card's done flag; returns the new value.
---@param model table
---@param col integer
---@param row integer
---@return boolean|nil
function M.toggle_done(model, col, row)
  local c = model.columns[col]
  local card = c and c.cards[row]
  if not card then
    return nil
  end
  card.done = not card.done
  return card.done
end

---Move a card one column (dx) or one row (dy); returns its new col, row.
---@param model table
---@param col integer
---@param row integer
---@param dx integer|nil
---@param dy integer|nil
---@return integer, integer
function M.move_card(model, col, row, dx, dy)
  local c = model.columns[col]
  local card = c and c.cards[row]
  if not card then
    return col, row
  end
  if dx and dx ~= 0 then
    local target = model.columns[col + dx]
    if not target then
      return col, row
    end
    table.remove(c.cards, row)
    target.cards[#target.cards + 1] = card
    local done = (config().kanban_done_column or "Done"):lower()
    if target.name:lower() == done then
      card.done = true
    elseif c.name:lower() == done then
      card.done = false
    end
    target.cards = sort_cards(target.cards)
    for i, x in ipairs(target.cards) do
      if x == card then
        return col + dx, i
      end
    end
    return col + dx, #target.cards
  end
  if dy and dy ~= 0 then
    local other = c.cards[row + dy]
    if not other then
      return col, row
    end
    c.cards[row], c.cards[row + dy] = other, card
    c.cards = sort_cards(c.cards)
    for i, x in ipairs(c.cards) do
      if x == card then
        return col, i
      end
    end
    return col, row
  end
  return col, row
end

---All `#kanban` notes in the vault.
---@param root string
---@return table[] { rel, path, title }
function M.boards(root)
  local sources = require("note-manager.sources.files")
  local _, items = sources.get({ root = root })
  local out = {}
  for _, item in ipairs(items) do
    if not sources.hidden(item.data.rel, item.data.tags) then
      for _, t in ipairs(item.data.tags or {}) do
        if is_kanban(t) then
          out[#out + 1] = { rel = item.data.rel, path = item.data.path }
          break
        end
      end
    end
  end
  return out
end

---Nearest `Kanban.md` from `dir` up to `root`.
---@param dir string
---@param root string
---@return string|nil
local function nearest_board(dir, root)
  local d = dir
  while d and d ~= "" do
    for _, name in ipairs({ "Kanban.md", "kanban.md" }) do
      local path = d .. "/" .. name
      if vim.fn.filereadable(path) == 1 then
        return path
      end
    end
    if d == root then
      break
    end
    local parent = vim.fn.fnamemodify(d, ":h")
    if parent == d then
      break
    end
    d = parent
  end
  return nil
end

local function root_for(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr or 0)
  local dir = path ~= "" and vim.fn.fnamemodify(path, ":h") or vim.fn.getcwd()
  return require("note-manager.git").root(dir) or dir
end

---Resolve the board for a note: a linked `#kanban` note, else nearest Kanban.md.
---@param bufnr integer|nil
---@return string|nil
function M.resolve(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  local root = root_for(bufnr)

  -- The current file is itself a board.
  if path ~= "" then
    for _, t in ipairs(require("note-manager.metadata").read(path).tags or {}) do
      if is_kanban(t) then
        return path
      end
    end
  end

  local boards = M.boards(root)
  local by_path = {}
  for _, b in ipairs(boards) do
    by_path[b.path] = true
  end

  local links = require("note-manager.links")
  local ctx = links.context(bufnr, root)
  local index = require("note-manager.index")
  local matches = {}
  for _, link in ipairs(links.links_in_buffer(bufnr)) do
    if link.file and link.file ~= "" then
      for _, candidate in ipairs(index.resolve(ctx.index, link.file, ctx.current_dir)) do
        if by_path[candidate] then
          matches[candidate] = true
        end
      end
    end
  end
  local found = vim.tbl_keys(matches)
  if #found == 1 then
    return found[1]
  elseif #found > 1 then
    return nil
  end

  if path ~= "" then
    local nearest = nearest_board(vim.fn.fnamemodify(path, ":h"), root)
    if nearest then
      return nearest
    end
  end
  return nil
end

---Boards relevant to a note: itself, the open board, or boards it links to.
---No nearest-Kanban fallback and no global board list.
---@param bufnr integer|nil
---@return string[]
function M.boards_for_note(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if ui and vim.api.nvim_get_current_buf() == ui.buf and vim.api.nvim_win_is_valid(ui.win) then
    return { ui.path }
  end

  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    return {}
  end

  for _, t in ipairs(require("note-manager.metadata").read(path).tags or {}) do
    if is_kanban(t) then
      return { path }
    end
  end
  local base = basename(path)
  if base == "Kanban.md" or base == "kanban.md" then
    return { path }
  end

  local root = root_for(bufnr)
  local boards = M.boards(root)
  if #boards == 0 then
    return {}
  end
  local by_path = {}
  for _, b in ipairs(boards) do
    by_path[b.path] = true
  end

  local links = require("note-manager.links")
  local ctx = links.context(bufnr, root)
  local index = require("note-manager.index")
  local out, seen = {}, {}
  for _, link in ipairs(links.links_in_buffer(bufnr)) do
    if link.file and link.file ~= "" then
      for _, candidate in ipairs(index.resolve(ctx.index, link.file, ctx.current_dir)) do
        if by_path[candidate] and not seen[candidate] then
          seen[candidate] = true
          out[#out + 1] = candidate
        end
      end
    end
  end
  table.sort(out)
  return out
end

---Card text as shown in the board (display text, board tags hidden).
---@param text string
---@return string
function M.card_view(text)
  return board_view_text(display_text(text))
end

---Open, not-done cards from a board, in column order.
---@param path string
---@return table[]
function M.open_cards(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then
    return {}
  end
  local model = M.normalize(M.parse(lines))
  local done_col = (config().kanban_done_column or "Done"):lower()
  local board = stem(basename(path))
  local out = {}
  for ci, col in ipairs(model.columns) do
    if col.name:lower() ~= done_col then
      for ri, card in ipairs(col.cards) do
        if not card.done then
          local f = flags(display_text(card.text))
          local done, total = 0, #(card.subtasks or {})
          for _, step in ipairs(card.subtasks or {}) do
            if step.done then
              done = done + 1
            end
          end
          out[#out + 1] = {
            path = path,
            board = board,
            column = col.name,
            col = ci,
            row = ri,
            lnum = card.lnum,
            text = M.card_view(card.text),
            raw = card.text,
            priority = f.p,
            easy = f.e,
            hard = f.h,
            subtasks_done = done,
            subtasks_total = total,
          }
        end
      end
    end
  end
  return out
end

-- ---------------------------------------------------------------------------
-- Floating board
-- ---------------------------------------------------------------------------

local function link_target(text)
  local target = text:match("%[%[([^%]|#]+)")
  if not target then
    return nil
  end
  target = vim.trim(target)
  if target == "" then
    return nil
  end
  if not target:match("%.md$") then
    target = target .. ".md"
  end
  return target
end

local progress_cache = {}

local function child_progress(card, dir, root)
  local target = link_target(card.text)
  if not target then
    return nil
  end
  local path = dir .. "/" .. target
  if vim.fn.filereadable(path) == 0 then
    path = root .. "/" .. target
  end
  if vim.fn.filereadable(path) == 0 then
    return nil
  end
  local cached = progress_cache[path]
  if cached ~= nil then
    if cached == false then
      return nil
    end
    return cached.done, cached.total
  end
  local is_board = false
  for _, t in ipairs(require("note-manager.metadata").read(path).tags or {}) do
    if is_kanban(t) then
      is_board = true
      break
    end
  end
  if not is_board then
    progress_cache[path] = false
    return nil
  end
  local model = M.parse(vim.fn.readfile(path))
  if #model.columns == 0 then
    return nil
  end
  local done, total = 0, 0
  for _, col in ipairs(model.columns) do
    for _, c in ipairs(col.cards) do
      total = total + 1
      if c.done then
        done = done + 1
      end
    end
  end
  progress_cache[path] = { done = done, total = total }
  return done, total
end

local function define_highlights()
  vim.api.nvim_set_hl(0, "NoteKanbanHeader", { link = "Title", default = true })
  vim.api.nvim_set_hl(0, "NoteKanbanActiveHeader", { link = "Underlined", default = true })
  vim.api.nvim_set_hl(0, "NoteKanbanDone", { link = "Comment", default = true })
  vim.api.nvim_set_hl(0, "NoteKanbanTired", { link = "Comment", default = true })
  vim.api.nvim_set_hl(0, "NoteKanbanEmpty", { link = "Comment", default = true })
  vim.api.nvim_set_hl(0, "NoteKanbanEasy", { link = "DiagnosticInfo", default = true })
  vim.api.nvim_set_hl(0, "NoteKanbanHard", { link = "DiagnosticWarn", default = true })
  vim.api.nvim_set_hl(0, "NoteKanbanPriority", { link = "DiagnosticError", default = true })
  vim.api.nvim_set_hl(0, "NoteKanbanTextEasy", { link = "DiagnosticInfo", default = true })
  vim.api.nvim_set_hl(0, "NoteKanbanTextHard", { link = "DiagnosticWarn", default = true })
  vim.api.nvim_set_hl(0, "NoteKanbanTextPriority", { link = "DiagnosticError", default = true })
  vim.api.nvim_set_hl(0, "NoteKanbanTextBold", { bold = true, default = true })
  vim.api.nvim_set_hl(0, "NoteKanbanCursor", { link = "Visual", default = true })
end

local function pad(text, width)
  local d = width - vim.fn.strdisplaywidth(text)
  return text .. string.rep(" ", math.max(0, d))
end

local function truncate(text, width)
  if vim.fn.strdisplaywidth(text) <= width then
    return text
  end
  local out = ""
  for _, ch in ipairs(vim.fn.split(text, "\\zs")) do
    if vim.fn.strdisplaywidth(out .. ch) > width - 1 then
      break
    end
    out = out .. ch
  end
  return out .. "…"
end

local function card_display(card, dir, root)
  local text = display_text(card.text)
  if config().kanban_hide_tags ~= false then
    text = board_view_text(text)
  end
  local task_len = #text
  local extras = {}
  if card.subtasks and #card.subtasks > 0 then
    local done = 0
    for _, step in ipairs(card.subtasks) do
      if step.done then
        done = done + 1
      end
    end
    extras[#extras + 1] = done .. "/" .. #card.subtasks
  end
  local done, total = child_progress(card, dir, root)
  if done then
    extras[#extras + 1] = done .. "/" .. total
  end
  if #extras > 0 then
    text = text .. " · " .. table.concat(extras, " · ")
  end
  return "[" .. (card.done and "x" or " ") .. "] " .. text, task_len
end

local function compute_widths(cols, dir, root)
  local n = #cols
  local max_total = math.max(20, vim.o.columns - 6)
  local per = math.floor((max_total - (n - 1)) / n) - 2
  local min_w = math.max(4, math.min(14, per))
  local widths = {}
  for i, col in ipairs(cols) do
    local w = vim.fn.strdisplaywidth(col.name .. " (" .. #col.cards .. ")")
    for _, card in ipairs(col.cards) do
      w = math.max(w, vim.fn.strdisplaywidth(card_display(card, dir, root)))
    end
    if #col.cards == 0 then
      w = math.max(w, 7)
    end
    widths[i] = math.max(min_w, math.min(40, w))
  end
  local total = 0
  for _, w in ipairs(widths) do
    total = total + w + 2
  end
  local overflow = total - max_total
  while overflow > 0 do
    local idx, best = nil, min_w
    for i, w in ipairs(widths) do
      if w > best then
        idx, best = i, w
      end
    end
    if not idx then
      break
    end
    widths[idx] = widths[idx] - 1
    total = total - 1
    overflow = overflow - 1
  end
  return widths, total
end

local function render()
  if not ui or not vim.api.nvim_win_is_valid(ui.win) then
    return
  end
  progress_cache = {}
  local cols = ui.model.columns
  local dir = vim.fn.fnamemodify(ui.path, ":h")
  local widths, total = compute_widths(cols, dir, ui.root)
  local starts = {}
  local offset = 0
  for i, w in ipairs(widths) do
    starts[i] = offset
    offset = offset + w + 2
  end
  ui.starts = starts
  ui.widths = widths

  local max_rows = 1
  for _, col in ipairs(cols) do
    max_rows = math.max(max_rows, #col.cards)
  end

  local lines = {}
  local header = {}
  for i, col in ipairs(cols) do
    local label = col.name .. " (" .. #col.cards .. ")"
    header[i] = " " .. pad(truncate(label, widths[i]), widths[i]) .. " "
  end
  lines[1] = table.concat(header)

  local displays = {}
  for r = 1, max_rows do
    local segs = {}
    for i, col in ipairs(cols) do
      local card = col.cards[r]
      local text
      if card then
        local display, task_len = card_display(card, dir, ui.root)
        text = truncate(display, widths[i])
        displays[#displays + 1] = {
          card = card,
          text = text,
          task_len = task_len,
          col = i,
          row = r,
        }
      elseif r == 1 then
        text = "(empty)"
      else
        text = ""
      end
      segs[i] = " " .. pad(text, widths[i]) .. " "
    end
    lines[#lines + 1] = table.concat(segs)
  end

  vim.bo[ui.buf].modifiable = true
  vim.api.nvim_buf_set_lines(ui.buf, 0, -1, false, lines)
  vim.bo[ui.buf].modifiable = false

  local ns = ui.ns
  vim.api.nvim_buf_clear_namespace(ui.buf, ns, 0, -1)
  for i, col in ipairs(cols) do
    local label = truncate(col.name .. " (" .. #col.cards .. ")", widths[i])
    local start = starts[i] + 1
    local group = (i == ui.col) and "NoteKanbanActiveHeader" or "NoteKanbanHeader"
    vim.api.nvim_buf_set_extmark(ui.buf, ns, 0, start, {
      end_col = start + #label,
      hl_group = group,
      priority = 10,
    })
  end
  local hide_tags = config().kanban_hide_tags ~= false
  for _, item in ipairs(displays) do
    local card, text, i, r = item.card, item.text, item.col, item.row
    local line = r
    local cstart = starts[i] + 1
    local cend = cstart + #text
    local base = nil
    local flagged = flags(display_text(card.text))
    if ui.tired and flagged.h then
      base = "NoteKanbanTired"
    elseif card.done then
      base = "NoteKanbanDone"
    end
    if base then
      vim.api.nvim_buf_set_extmark(ui.buf, ns, line, cstart, {
        end_col = cend,
        hl_group = base,
        priority = 10,
      })
    end
    if not card.done then
      if hide_tags then
        if not (ui.tired and flagged.h) then
          local tstart = cstart + 4
          local tend = math.min(cstart + 4 + item.task_len, cend)
          if tend > tstart then
            local group
            if flagged.p and not flagged.e and not flagged.h then
              group = "NoteKanbanTextPriority"
            elseif flagged.e then
              group = "NoteKanbanTextEasy"
            elseif flagged.h then
              group = "NoteKanbanTextHard"
            end
            if group then
              vim.api.nvim_buf_set_extmark(ui.buf, ns, line, tstart, {
                end_col = tend,
                hl_group = group,
                priority = 15,
              })
            end
            if flagged.p then
              vim.api.nvim_buf_set_extmark(ui.buf, ns, line, tstart, {
                end_col = tend,
                hl_group = "NoteKanbanTextBold",
                priority = 16,
              })
            end
          end
        end
      else
        for _, tag in ipairs(scan_tags(text)) do
          local s = cstart + (tag.start - 1)
          local e = math.min(cend, s + 1 + #tag.token)
          if s < e then
            local priority = tag.token:find("p", 1, true) ~= nil
            local effort = tag.token:find("[eh]")
            local effort_group
            if effort then
              if tag.token:sub(effort, effort) == "e" then
                effort_group = "NoteKanbanEasy"
              elseif ui.tired then
                effort_group = "NoteKanbanTired"
              else
                effort_group = "NoteKanbanHard"
              end
            end
            local group
            if priority then
              group = "NoteKanbanPriority"
            elseif effort_group then
              group = effort_group
            else
              group = "NoteKanbanHard"
            end
            vim.api.nvim_buf_set_extmark(ui.buf, ns, line, s, {
              end_col = e,
              hl_group = group,
              priority = 20,
            })
            if priority and effort and effort_group then
              local es = s + effort
              local ee = math.min(e, es + 1)
              if es < ee then
                vim.api.nvim_buf_set_extmark(ui.buf, ns, line, es, {
                  end_col = ee,
                  hl_group = effort_group,
                  priority = 25,
                })
              end
            end
          end
        end
      end
    end
    if i == ui.col and r == ui.row then
      vim.api.nvim_buf_set_extmark(ui.buf, ns, line, starts[i], {
        end_col = starts[i] + widths[i] + 2,
        hl_group = "NoteKanbanCursor",
        priority = 100,
      })
    end
  end
  for i, col in ipairs(cols) do
    if #col.cards == 0 then
      local text = truncate("(empty)", widths[i])
      vim.api.nvim_buf_set_extmark(ui.buf, ns, 1, starts[i] + 1, {
        end_col = starts[i] + 1 + #text,
        hl_group = "NoteKanbanEmpty",
        priority = 10,
      })
    end
  end

  local height = math.min(#lines, math.max(3, vim.o.lines - 6))
  local row = math.max(0, math.floor((vim.o.lines - height - 2) / 2))
  local col = math.max(0, math.floor((vim.o.columns - total - 2) / 2))
  vim.api.nvim_win_set_config(ui.win, {
    relative = "editor",
    row = row,
    col = col,
    width = total,
    height = height,
    title = " " .. ui.title .. " ",
    title_pos = "center",
  })
end

local function write_model()
  if not ui then
    return
  end
  local lines = M.format(ui.model)
  local src = ui.src
  if src and vim.api.nvim_buf_is_valid(src) then
    local was = vim.bo[src].modifiable
    vim.bo[src].modifiable = true
    vim.api.nvim_buf_set_lines(src, 0, -1, false, lines)
    local ok, err = pcall(vim.api.nvim_buf_call, src, function()
      vim.cmd("silent write")
    end)
    vim.bo[src].modifiable = was
    if not ok then
      notify("could not save board: " .. tostring(err), vim.log.levels.ERROR)
    end
    ui.model = M.normalize(M.parse(vim.api.nvim_buf_get_lines(src, 0, -1, false)))
  else
    vim.fn.writefile(lines, ui.path)
    ui.model = M.normalize(M.parse(lines))
  end
  invalidate()
end

local function redraw()
  if not ui or not vim.api.nvim_win_is_valid(ui.win) then
    return
  end
  local col = math.max(1, math.min(ui.col, #ui.model.columns))
  ui.col = col
  local cards = ui.model.columns[col].cards
  ui.row = math.max(0, math.min(ui.row, #cards))
  render()
  if not ui or not vim.api.nvim_win_is_valid(ui.win) then
    return
  end
  local line = ui.row == 0 and 1 or (ui.row + 1)
  local scol = (ui.starts[col] or 0) + 1
  vim.api.nvim_win_set_cursor(ui.win, { line, scol })
end

local function current_card()
  if not ui then
    return nil
  end
  local col = ui.model.columns[ui.col]
  return col and col.cards[ui.row]
end

local function save_and_redraw()
  write_model()
  redraw()
end

local function move_col(dx)
  if not ui then
    return
  end
  ui.col = math.max(1, math.min(ui.col + dx, #ui.model.columns))
  local cards = ui.model.columns[ui.col].cards
  if ui.row == 0 and #cards > 0 then
    ui.row = 1
  else
    ui.row = math.max(0, math.min(ui.row, #cards))
  end
  redraw()
end

local function move_row(dy)
  if not ui then
    return
  end
  local cards = ui.model.columns[ui.col].cards
  ui.row = math.max(0, math.min(ui.row + dy, #cards))
  redraw()
end

local function move_card_action(dx, dy)
  if not current_card() then
    return
  end
  local col, row = M.move_card(ui.model, ui.col, ui.row, dx, dy)
  if col == ui.col and row == ui.row then
    return
  end
  ui.col, ui.row = col, row
  save_and_redraw()
end

local function toggle_action()
  if not current_card() then
    return
  end
  M.toggle_done(ui.model, ui.col, ui.row)
  save_and_redraw()
end

local function add_action()
  if not ui then
    return
  end
  local name = ui.model.columns[ui.col].name
  vim.ui.input({ prompt = "New card (" .. name .. "): " }, function(input)
    if not ui then
      return
    end
    if input == nil or vim.trim(input) == "" then
      return
    end
    local row = M.add_card(ui.model, ui.col, input)
    if row then
      ui.row = row
    end
    save_and_redraw()
  end)
end

local function edit_action()
  local card = current_card()
  if not card then
    return
  end
  local target, alias = card.text:match("^%[%[([^%]|]+)|([^%]]+)%]%]$")
  local simple = (not target) and card.text:match("^%[%[([^%]]+)%]%]$") or nil
  local default = alias or simple or card.text
  vim.ui.input({ prompt = "Edit card: ", default = default }, function(input)
    if not ui then
      return
    end
    if input == nil then
      return
    end
    input = vim.trim(input)
    if input == "" then
      return
    end
    local col, row = ui.col, ui.row
    local new_row
    if target then
      if input ~= alias then
        new_row = M.edit_card(ui.model, col, row, "[[" .. target .. "|" .. input .. "]]")
      end
    elseif simple then
      if input ~= simple then
        new_row = M.edit_card(ui.model, col, row, "[[" .. simple .. "|" .. input .. "]]")
      end
    else
      new_row = M.edit_card(ui.model, col, row, input)
    end
    if new_row then
      ui.row = new_row
    end
    save_and_redraw()
  end)
end

local function delete_action()
  local card = current_card()
  if not card then
    return
  end
  if vim.fn.confirm("Delete card?\n" .. display_text(card.text), "&Yes\n&No", 2) ~= 1 then
    return
  end
  ui.row = M.delete_card(ui.model, ui.col, ui.row)
  save_and_redraw()
end

local function child_action()
  local card = current_card()
  if not card then
    return
  end
  if card.text:match("%[%[.-%]%]") then
    notify("card already links a board", vim.log.levels.WARN)
    return
  end
  local path = M.child({ bufnr = ui.src, lnum = card.lnum })
  if path and ui and vim.api.nvim_buf_is_valid(ui.src) then
    ui.model = M.normalize(M.parse(vim.api.nvim_buf_get_lines(ui.src, 0, -1, false)))
    redraw()
  end
end

local function open_card_action()
  if not ui then
    return
  end
  local card = current_card()
  local lnum = card and card.lnum or 1
  local path = ui.path
  M.close()
  vim.cmd("hide edit " .. vim.fn.fnameescape(path))
  vim.api.nvim_win_set_cursor(0, { math.max(1, lnum), 0 })
end

local function read_source(src, path)
  if src and vim.api.nvim_buf_is_valid(src) and vim.bo[src].modified then
    return vim.api.nvim_buf_get_lines(src, 0, -1, false)
  end
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or type(lines) ~= "table" then
    if src and vim.api.nvim_buf_is_valid(src) then
      return vim.api.nvim_buf_get_lines(src, 0, -1, false)
    end
    return {}
  end
  if src and vim.api.nvim_buf_is_valid(src) then
    local current = vim.api.nvim_buf_get_lines(src, 0, -1, false)
    if table.concat(current, "\n") ~= table.concat(lines, "\n") then
      local was = vim.bo[src].modifiable
      vim.bo[src].modifiable = true
      vim.api.nvim_buf_set_lines(src, 0, -1, false, lines)
      vim.bo[src].modified = false
      vim.bo[src].modifiable = was
    end
  end
  return lines
end

local function reload_action()
  if not ui then
    return
  end
  ui.model = M.normalize(M.parse(read_source(ui.src, ui.path)))
  ui.col = math.max(1, math.min(ui.col, #ui.model.columns))
  redraw()
end

local function tired_action()
  if not ui then
    return
  end
  ui.tired = not ui.tired
  vim.notify("note_manager: tired mode " .. (ui.tired and "on" or "off"), vim.log.levels.INFO)
  redraw()
end

local function help_action()
  if not ui then
    return
  end
  local lines = {
    "Kanban",
    "",
    "tags: #p priority, #e easy, #h hard",
    "      (#pe/#ph/#hp/#ep combine them)",
    "      hidden here; e/o shows the raw text",
    "",
    "j / k   previous / next column",
    "h / t   next / previous card",
    "J / K   move card left / right",
    "H / T   move card down / up",
    "n       toggle done",
    "a       add card",
    "e       edit card",
    "d       delete card",
    "c       create child board",
    "s       card subtasks",
    "o       open in markdown",
    "x       toggle tired mode (dim hard cards)",
    "R       reload from disk",
    "q       close",
  }
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  local width = 0
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  width = width + 2
  local height = #lines
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    style = "minimal",
    border = "rounded",
    row = math.max(0, math.floor((vim.o.lines - height - 2) / 2)),
    col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
    width = width,
    height = height,
    title = " Keys ",
    title_pos = "center",
    zindex = 60,
  })
  for _, key in ipairs({ "q", "?", "<Esc>" }) do
    vim.keymap.set("n", key, function()
      if vim.api.nvim_win_is_valid(win) then
        pcall(vim.api.nvim_win_close, win, true)
      end
    end, { buffer = buf, nowait = true, silent = true })
  end
end

-- ---------------------------------------------------------------------------
-- Subtask popup
-- ---------------------------------------------------------------------------

local function sub_close()
  if not sub then
    return
  end
  local win, buf = sub.win, sub.buf
  sub = nil
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  if buf and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
end

local function sub_render()
  if not sub or not vim.api.nvim_win_is_valid(sub.win) then
    return
  end
  local card = sub.card
  if not card then
    sub_close()
    return
  end
  if #card.subtasks == 0 then
    sub.row = 0
  elseif sub.row < 1 then
    sub.row = 1
  elseif sub.row > #card.subtasks then
    sub.row = #card.subtasks
  end
  local lines = {}
  for _, task in ipairs(card.subtasks) do
    lines[#lines + 1] = "[" .. (task.done and "x" or " ") .. "] " .. task.text
  end
  if #card.subtasks == 0 then
    lines[#lines + 1] = "(no subtasks)"
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "j/k or h/t: move · n: toggle"
  lines[#lines + 1] = "a: add · e: edit · d: delete · q: close"
  local max_width = 24
  for _, line in ipairs(lines) do
    max_width = math.max(max_width, vim.fn.strdisplaywidth(line))
  end
  local width = math.min(max_width + 2, math.max(20, vim.o.columns - 6))
  local text_width = math.max(1, width - 2)
  for i, line in ipairs(lines) do
    lines[i] = truncate(line, text_width)
  end
  local height = math.min(#lines, math.max(3, vim.o.lines - 6))
  vim.bo[sub.buf].modifiable = true
  vim.api.nvim_buf_set_lines(sub.buf, 0, -1, false, lines)
  vim.bo[sub.buf].modifiable = false

  local ns = sub.ns
  vim.api.nvim_buf_clear_namespace(sub.buf, ns, 0, -1)
  for i, task in ipairs(card.subtasks) do
    local line = lines[i] or ""
    if task.done then
      vim.api.nvim_buf_set_extmark(sub.buf, ns, i - 1, 0, {
        end_col = #line,
        hl_group = "NoteKanbanDone",
        priority = 10,
      })
    end
    if i == sub.row then
      vim.api.nvim_buf_set_extmark(sub.buf, ns, i - 1, 0, {
        end_col = #line,
        hl_group = "NoteKanbanCursor",
        priority = 100,
      })
    end
  end
  if #card.subtasks == 0 then
    local line = lines[1] or ""
    vim.api.nvim_buf_set_extmark(sub.buf, ns, 0, 0, {
      end_col = #line,
      hl_group = "NoteKanbanEmpty",
      priority = 10,
    })
  end
  for i = #lines - 1, #lines do
    local line = lines[i] or ""
    vim.api.nvim_buf_set_extmark(sub.buf, ns, i - 1, 0, {
      end_col = #line,
      hl_group = "NoteKanbanEmpty",
      priority = 10,
    })
  end
  local row = math.max(0, math.floor((vim.o.lines - height - 2) / 2))
  local col = math.max(0, math.floor((vim.o.columns - width - 2) / 2))
  vim.api.nvim_win_set_config(sub.win, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = height,
    title = " Subtasks ",
    title_pos = "center",
  })
  local line = sub.row > 0 and sub.row or 1
  vim.api.nvim_win_set_cursor(sub.win, { line, 0 })
end

local function sub_save()
  if not sub then
    return
  end
  if not ui then
    sub_close()
    return
  end
  write_model()
  redraw()
  local col = ui.model.columns[sub.col]
  local card = col and col.cards[sub.card_row]
  if not card then
    sub_close()
    return
  end
  sub.card = card
  if #card.subtasks == 0 then
    sub.row = 0
  else
    sub.row = math.max(1, math.min(sub.row, #card.subtasks))
  end
  sub_render()
end

local function sub_current()
  if not sub or not sub.card then
    return nil
  end
  return sub.card.subtasks[sub.row]
end

local function sub_move(dy)
  if not sub or not sub.card then
    return
  end
  local n = #sub.card.subtasks
  if n == 0 then
    return
  end
  sub.row = math.max(1, math.min(sub.row + dy, n))
  sub_render()
end

local function sub_toggle()
  local task = sub_current()
  if not task then
    return
  end
  task.done = not task.done
  sub_save()
end

local function sub_add()
  if not sub then
    return
  end
  vim.ui.input({ prompt = "New subtask: " }, function(input)
    if not sub or input == nil then
      return
    end
    input = vim.trim(input)
    if input == "" or not sub.card then
      return
    end
    sub.card.subtasks[#sub.card.subtasks + 1] = { text = input, done = false }
    sub.row = #sub.card.subtasks
    sub_save()
  end)
end

local function sub_edit()
  local task = sub_current()
  if not task then
    return
  end
  vim.ui.input({ prompt = "Edit subtask: ", default = task.text }, function(input)
    if not sub or input == nil then
      return
    end
    input = vim.trim(input)
    if input == "" then
      return
    end
    task.text = input
    sub_save()
  end)
end

local function sub_delete()
  local task = sub_current()
  if not task then
    return
  end
  if vim.fn.confirm("Delete subtask?\n" .. task.text, "&Yes\n&No", 2) ~= 1 then
    return
  end
  if not sub or not sub.card then
    return
  end
  table.remove(sub.card.subtasks, sub.row)
  if sub.row > #sub.card.subtasks then
    sub.row = #sub.card.subtasks
  end
  sub_save()
end

local function sub_open()
  if not ui then
    return
  end
  local card = current_card()
  if not card then
    return
  end
  if sub then
    sub_close()
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "note-manager-kanban"
  sub = {
    col = ui.col,
    card_row = ui.row,
    row = #card.subtasks > 0 and 1 or 0,
    card = card,
    buf = buf,
    win = nil,
    ns = vim.api.nvim_create_namespace("note-manager-kanban-subtasks"),
  }
  sub.win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    style = "minimal",
    border = "rounded",
    row = 1,
    col = 1,
    width = 30,
    height = 5,
    title = " Subtasks ",
    title_pos = "center",
    zindex = 60,
  })
  vim.wo[sub.win].wrap = false
  vim.wo[sub.win].scrolloff = 0
  vim.wo[sub.win].sidescrolloff = 0
  local win = sub.win
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if sub and sub.win == win then
        sub = nil
      end
    end,
  })
  local function map(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, {
      buffer = buf,
      nowait = true,
      silent = true,
      desc = desc,
    })
  end
  map("j", function() sub_move(1) end, "Next subtask")
  map("h", function() sub_move(1) end, "Next subtask")
  map("<Down>", function() sub_move(1) end, "Next subtask")
  map("k", function() sub_move(-1) end, "Previous subtask")
  map("t", function() sub_move(-1) end, "Previous subtask")
  map("<Up>", function() sub_move(-1) end, "Previous subtask")
  map("n", sub_toggle, "Toggle subtask")
  map("a", sub_add, "Add subtask")
  map("e", sub_edit, "Edit subtask")
  map("d", sub_delete, "Delete subtask")
  map("q", sub_close, "Close subtasks")
  map("<Esc>", sub_close, "Close subtasks")
  sub_render()
end

local function set_keymaps(buf)
  local function map(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { buffer = buf, nowait = true, silent = true, desc = desc })
  end
  map("j", function() move_col(-1) end, "Previous column")
  map("k", function() move_col(1) end, "Next column")
  map("h", function() move_row(1) end, "Next card")
  map("t", function() move_row(-1) end, "Previous card")
  map("J", function() move_card_action(-1, 0) end, "Move card left")
  map("K", function() move_card_action(1, 0) end, "Move card right")
  map("H", function() move_card_action(0, 1) end, "Move card down")
  map("T", function() move_card_action(0, -1) end, "Move card up")
  map("n", toggle_action, "Toggle done")
  map("a", add_action, "Add card")
  map("e", edit_action, "Edit card")
  map("d", delete_action, "Delete card")
  map("c", child_action, "Create child board")
  map("s", sub_open, "Card subtasks")
  map("o", open_card_action, "Open in markdown")
  map("x", tired_action, "Toggle tired mode")
  map("R", reload_action, "Reload")
  map("q", M.close, "Close board")
  map("<Esc>", M.close, "Close board")
  map("?", help_action, "Help")
end

---Open a board in a floating grid.
---@param path string
---@param opts table|nil { col?, row? }
---@return integer|nil buffer
function M.open(path, opts)
  opts = opts or {}
  if ui then
    M.close()
  end
  define_highlights()
  local src = vim.fn.bufadd(path)
  vim.fn.bufload(src)
  local lines = read_source(src, path)
  local model = M.normalize(M.parse(lines))
  if #model.columns == 0 then
    notify("not a kanban board: " .. basename(path), vim.log.levels.WARN)
    return nil
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "note-manager-kanban"
  local dir = vim.fn.fnamemodify(path, ":h")
  local start_col, start_row = 1, 0
  if opts.col then
    start_col = opts.col
    start_row = opts.row or 1
  else
    for i, col in ipairs(model.columns) do
      if #col.cards > 0 then
        start_col, start_row = i, 1
        break
      end
    end
  end
  ui = {
    path = path,
    src = src,
    buf = buf,
    win = nil,
    model = model,
    col = start_col,
    row = start_row,
    tired = false,
    ns = vim.api.nvim_create_namespace("note-manager-kanban"),
    starts = {},
    widths = {},
    root = require("note-manager.git").root(dir) or dir,
    title = model.title ~= "" and model.title or stem(basename(path)),
  }
  ui.win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    style = "minimal",
    border = "rounded",
    row = 1,
    col = 1,
    width = 40,
    height = 10,
    title = " " .. ui.title .. " ",
    title_pos = "center",
    zindex = 50,
  })
  vim.wo[ui.win].wrap = false
  vim.wo[ui.win].scrolloff = 0
  vim.wo[ui.win].sidescrolloff = 0

  local win = ui.win
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if ui and ui.win == win then
        ui = nil
        if sub then
          sub_close()
        end
      end
    end,
  })
  set_keymaps(buf)
  redraw()
  return buf
end

---Close the floating board, if open.
function M.close()
  if sub then
    sub_close()
  end
  if not ui then
    return
  end
  local win, buf = ui.win, ui.buf
  ui = nil
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  if buf and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
end

---Whether the floating board is open.
---@return boolean
function M.is_open()
  return ui ~= nil and vim.api.nvim_win_is_valid(ui.win)
end

---Focus the open board, if any.
function M.focus()
  if ui and vim.api.nvim_win_is_valid(ui.win) then
    vim.api.nvim_set_current_win(ui.win)
  end
end

---Path of the open board.
---@return string|nil
function M.current_path()
  return ui and ui.path or nil
end

---Buffer of the open board.
---@return integer|nil
function M.current_buffer()
  return ui and ui.buf or nil
end

---Internal: the open board state (for tests).
function M._state()
  return ui
end

---Pick from all `#kanban` boards.
---@param opts table|nil { root, telescope }
function M.pick(opts)
  opts = opts or {}
  local bufnr = vim.api.nvim_get_current_buf()
  local root = opts.root or root_for(bufnr)
  local boards = M.boards(root)
  if #boards == 0 then
    notify("no kanban boards found", vim.log.levels.INFO)
    return
  end

  local ok, pickers = pcall(require, "telescope.pickers")
  if not ok then
    notify("telescope.nvim is required to pick boards", vim.log.levels.ERROR)
    return
  end
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")

  local telescope_opts = opts.telescope or {}
  local sorter = (conf.generic_sorter or conf.file_sorter)(telescope_opts)

  pickers.new(telescope_opts, {
    prompt_title = "Kanban Boards",
    finder = finders.new_table({
      results = boards,
      entry_maker = function(b)
        return {
          value = b,
          entry = b,
          ordinal = b.rel,
          display = b.rel,
          path = b.path,
          lnum = 1,
        }
      end,
    }),
    sorter = sorter,
    previewer = require("note-manager.preview").note_previewer(telescope_opts)
      or conf.file_previewer(telescope_opts),
    attach_mappings = function(prompt_bufnr)
      actions.select_default:replace(function()
        local sel = action_state.get_selected_entry()
        actions.close(prompt_bufnr)
        if sel and sel.entry then
          M.open(sel.entry.path)
        end
      end)
      return true
    end,
  }):find()
end

local function insert_link(bufnr, link)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  for i, line in ipairs(lines) do
    if line:match("^#+%s*[Tt]asks?%s*$") or line:match("^#+%s*[Kk]anban%s*$") then
      vim.api.nvim_buf_set_lines(bufnr, i, i, false, { "- " .. link })
      return
    end
  end
  local row
  if bufnr == vim.api.nvim_get_current_buf() then
    row = vim.api.nvim_win_get_cursor(0)[1] - 1
  else
    row = #lines
  end
  if row >= #lines then
    vim.api.nvim_buf_set_lines(bufnr, #lines, #lines, false, { link })
  elseif vim.trim(lines[row + 1] or "") == "" then
    vim.api.nvim_buf_set_lines(bufnr, row, row + 1, false, { link })
  else
    vim.api.nvim_buf_set_lines(bufnr, row + 1, row + 1, false, { link })
  end
end

local function new_model(title, parent_title)
  return {
    prelude = {
      "---",
      "tags: [" .. tag() .. "]",
      "---",
      "",
      "# " .. title,
      "",
      "> Part of [[" .. parent_title .. "]]",
      "",
    },
    columns = M.empty_columns(),
  }
end

---Create a board linked from the current note (both directions).
---@param opts table|nil { name?, path?, dir?, bufnr? }
---@return string|nil path
function M.create(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local note_path = opts.path or vim.api.nvim_buf_get_name(bufnr)
  if note_path == "" then
    notify("current buffer has no file", vim.log.levels.WARN)
    return nil
  end
  local dir = opts.dir or vim.fn.fnamemodify(note_path, ":h")
  local note_stem = stem(basename(note_path))

  local name = vim.trim(opts.name or "")
  if name == "" then
    name = note_stem .. " Kanban"
  end
  if not name:match("%.md$") then
    name = name .. ".md"
  end
  local path = dir .. "/" .. name
  if vim.fn.filereadable(path) == 1 then
    notify("board already exists: " .. name, vim.log.levels.WARN)
    return path
  end

  local title = stem(basename(path))
  if not M.write(path, new_model(title, note_stem)) then
    return nil
  end
  insert_link(bufnr, "[[" .. title .. "]]")
  save(bufnr)
  notify("created board " .. title)
  return path
end

---Create a child board from the card on the cursor line.
---@param opts table|nil { name?, bufnr?, lnum? }
---@return string|nil path
function M.child(opts)
  opts = opts or {}
  if not opts.bufnr and ui and vim.api.nvim_get_current_buf() == ui.buf then
    local card = ui.model.columns[ui.col] and ui.model.columns[ui.col].cards[ui.row]
    if not card then
      notify("no card selected", vim.log.levels.WARN)
      return nil
    end
    opts.bufnr = ui.src
    opts.lnum = card.lnum
  end
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local parent_path = vim.api.nvim_buf_get_name(bufnr)
  if parent_path == "" then
    notify("current buffer has no file", vim.log.levels.WARN)
    return nil
  end
  local lnum = opts.lnum or vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1] or ""
  local indent, mark, text = line:match("^(%s*)%-%s*%[([ xX]?)%]%s*(.*)$")
  if not indent or vim.trim(text) == "" then
    notify("no card on this line", vim.log.levels.WARN)
    return nil
  end
  if text:match("%[%[.-%]%]") then
    notify("card already links a board", vim.log.levels.WARN)
    return nil
  end

  local dir = vim.fn.fnamemodify(parent_path, ":h")
  local name = vim.trim(opts.name or "")
  if name == "" then
    name = sanitize((text:gsub("#%S+", ""):gsub("%s+", " ")))
    if vim.fn.strchars(name) > 60 then
      name = vim.trim(vim.fn.strcharpart(name, 0, 60))
    end
    if name == "" then
      name = "Child"
    end
    name = name .. " Kanban"
  end
  if not name:match("%.md$") then
    name = name .. ".md"
  end
  local path = dir .. "/" .. name
  if vim.fn.filereadable(path) == 1 then
    notify("board already exists: " .. name, vim.log.levels.WARN)
    return path
  end

  local title = stem(basename(path))
  if not M.write(path, new_model(title, stem(basename(parent_path)))) then
    return nil
  end
  local display = text:gsub("|", "/")
  local replacement = string.format("%s- [%s] [[%s|%s]]", indent, mark:lower() == "x" and "x" or " ", title, display)
  vim.api.nvim_buf_set_lines(bufnr, lnum - 1, lnum, false, { replacement })
  save(bufnr)
  notify("created child board " .. title)
  return path
end

return M

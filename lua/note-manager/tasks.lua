-- Actionable queues: todo notes, due reviews, inline checkboxes, contextual
-- kanban cards, and maintenance/health lists.
local M = {}

local TTL = 5000
local base_cache = {}
local board_cache = {}
local context_cache = {}
local augroup

local function config()
  return require("note-manager.config").get()
end

local function tags_mod()
  return require("note-manager.tags")
end

local function now()
  return vim.uv.now()
end

local function root_for(bufnr)
  local kanban = require("note-manager.kanban")
  if kanban.is_open() and vim.api.nvim_get_current_buf() == kanban.current_buffer() then
    local board = kanban.current_path()
    if board then
      local dir = vim.fn.fnamemodify(board, ":h")
      return require("note-manager.git").root(dir) or dir
    end
  end
  local path = vim.api.nvim_buf_get_name(bufnr or 0)
  local dir = path ~= "" and vim.fn.fnamemodify(path, ":h") or vim.fn.getcwd()
  return require("note-manager.git").root(dir) or dir
end

---Clear task/metric caches after a write.
function M.invalidate()
  base_cache = {}
  board_cache = {}
  context_cache = {}
end

---Install cache invalidation for direct edits and file removals.
function M.setup()
  if augroup then
    return
  end
  augroup = vim.api.nvim_create_augroup("NoteManagerTasks", { clear = true })
  vim.api.nvim_create_autocmd({ "BufWritePost", "BufDelete", "BufWipeout" }, {
    group = augroup,
    callback = function()
      M.invalidate()
      require("note-manager.health").invalidate()
    end,
  })
end

local function by_rel(a, b)
  return a.rel < b.rel
end

local function tag_matches(tags, wanted)
  wanted = tags_mod().normalize(wanted or "")
  if wanted == "" then
    return false
  end
  for _, t in ipairs(tags or {}) do
    local n = tags_mod().normalize(t)
    if n == wanted or n:sub(1, #wanted + 1) == wanted .. "/" then
      return true
    end
  end
  return false
end

local function is_board_file(item, kanban_tag)
  local base = vim.fn.fnamemodify(item.data.path, ":t")
  if base == "Kanban.md" or base == "kanban.md" then
    return true
  end
  for _, t in ipairs(item.data.tags or {}) do
    if tags_mod().normalize(t) == tags_mod().normalize(kanban_tag) then
      return true
    end
  end
  return false
end

local function todo_entries(root)
  local sources = require("note-manager.sources.files")
  local _, items = sources.get({ root = root })
  local wanted = config().todo_tag or "todo"
  local out = {}
  for _, item in ipairs(items) do
    if
      not sources.hidden(item.data.rel, item.data.tags)
      and tag_matches(item.data.tags, wanted)
    then
      out[#out + 1] = { rel = item.data.rel, path = item.data.path }
    end
  end
  table.sort(out, by_rel)
  return out
end

local function review_entries(root)
  if config().review == false then
    return {}
  end
  local out = {}
  for _, e in ipairs(require("note-manager.review").due_notes(root, { limit = 0 })) do
    out[#out + 1] = { rel = e.rel, path = e.path, due = e.due }
  end
  return out
end

local function scan_inline(item)
  local ok, lines = pcall(vim.fn.readfile, item.data.path)
  if not ok then
    return {}
  end
  local out = {}
  local first = lines[1] and lines[1]:gsub("^\239\187\191", "") or ""
  local in_frontmatter = first:match("^%-%-%-%s*$") ~= nil
  local fence = nil
  local start = in_frontmatter and 2 or 1

  for i = start, #lines do
    local line = lines[i]
    if in_frontmatter then
      if line:match("^%-%-%-%s*$") or line:match("^%.%.%.%s*$") then
        in_frontmatter = false
      end
    else
      local marker = line:match("^%s*(```)") or line:match("^%s*(~~~)")
      if marker then
        local m = marker:sub(1, 3)
        if fence == m then
          fence = nil
        else
          fence = m
        end
      elseif not fence then
        local text = line:match("^%s*[-*+]%s+%[ %]%s+(.+)$")
        if text and vim.trim(text) ~= "" then
          out[#out + 1] = {
            rel = item.data.rel,
            path = item.data.path,
            lnum = i,
            text = vim.trim(text),
          }
        end
      end
    end
  end
  return out
end

local function inline_entries(root)
  local sources = require("note-manager.sources.files")
  local _, items = sources.get({ root = root })
  local kanban_tag = config().kanban_tag or "kanban"
  local out = {}
  for _, item in ipairs(items) do
    if
      not sources.hidden(item.data.rel, item.data.tags)
      and not is_board_file(item, kanban_tag)
    then
      local tasks = scan_inline(item)
      for _, task in ipairs(tasks) do
        out[#out + 1] = task
      end
    end
  end
  table.sort(out, function(a, b)
    if a.rel ~= b.rel then
      return a.rel < b.rel
    end
    return a.lnum < b.lnum
  end)
  return out
end

local function base_metrics(root)
  local cached = base_cache[root]
  if cached and (now() - cached.time) < TTL then
    return cached.data
  end
  local data = {
    todo = todo_entries(root),
    reviews = review_entries(root),
    inline = inline_entries(root),
    health = require("note-manager.health").metrics(root),
  }
  base_cache[root] = { time = now(), data = data }
  return data
end

local function board_data(path)
  local cached = board_cache[path]
  if cached and (now() - cached.time) < TTL then
    return cached.data
  end
  local cards = require("note-manager.kanban").open_cards(path)
  local priority = 0
  for _, card in ipairs(cards) do
    if card.priority then
      priority = priority + 1
    end
  end
  local data = {
    path = path,
    name = vim.fn.fnamemodify(path, ":t:r"),
    cards = cards,
    total = #cards,
    priority = priority,
  }
  board_cache[path] = { time = now(), data = data }
  return data
end

---Task counts and the kanban slice for a note.
---@param root string
---@param bufnr integer|nil
---@return table
function M.metrics(root, bufnr)
  local base = base_metrics(root)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local cached_context = context_cache[bufnr]
  local boards
  if cached_context and (now() - cached_context.time) < TTL then
    boards = cached_context.paths
  else
    boards = require("note-manager.kanban").boards_for_note(bufnr)
    context_cache[bufnr] = { time = now(), paths = boards }
  end
  local kanban, total, priority = {}, 0, 0
  for _, path in ipairs(boards) do
    local b = board_data(path)
    kanban[#kanban + 1] = b
    total = total + b.total
    priority = priority + b.priority
  end
  local health = base.health
  return {
    root = root,
    todo = base.todo,
    reviews = base.reviews,
    inline = base.inline,
    health = health,
    todo_count = #base.todo,
    review_count = #base.reviews,
    inline_count = #base.inline,
    unextracted = health.unextracted,
    split = health.split,
    hubs = #health.auto_hub,
    kanban = kanban,
    kanban_total = total,
    kanban_priority = priority,
  }
end

local function size_label(size)
  if not size or size <= 0 then
    return "0 B"
  end
  if size >= 1024 * 1024 then
    return string.format("%.1f MB", size / 1048576)
  end
  return string.format("%.1f kB", size / 1024)
end

local function note_entry(kind, e, suffix)
  return {
    kind = kind,
    path = e.path,
    rel = e.rel,
    lnum = 1,
    display = string.format("%-9s %s%s", kind, e.rel, suffix or ""),
    ordinal = kind .. " " .. e.rel,
  }
end

---Entries for one task category (except kanban, which is per board).
---@param root string
---@param kind string
---@return table[]
function M.entries(root, kind)
  local base = base_metrics(root)
  local health = base.health
  local out = {}
  if kind == "todo" then
    for _, e in ipairs(base.todo) do
      out[#out + 1] = note_entry("todo", e)
    end
  elseif kind == "review" then
    for _, e in ipairs(base.reviews) do
      out[#out + 1] = note_entry("review", e, "  " .. (e.due ~= "" and e.due or "new"))
    end
  elseif kind == "inline" then
    for _, e in ipairs(base.inline) do
      out[#out + 1] = {
        kind = "inline",
        path = e.path,
        rel = e.rel,
        lnum = e.lnum,
        text = e.text,
        display = string.format("%-9s %s:%d  %s", "inline", e.rel, e.lnum, e.text),
        ordinal = "inline " .. e.rel .. " " .. e.text,
      }
    end
  elseif kind == "refs" then
    for _, e in ipairs(health.unextracted_list) do
      out[#out + 1] = note_entry("ref", e)
    end
  elseif kind == "splits" then
    for _, e in ipairs(health.split_list) do
      out[#out + 1] = note_entry("split", e, "  " .. size_label(e.size))
    end
  elseif kind == "hubs" then
    for _, e in ipairs(health.auto_hub) do
      out[#out + 1] = {
        kind = "hub",
        path = root .. "/" .. e.rel,
        rel = e.rel,
        lnum = 1,
        display = string.format("%-9s %s  (%d links)", "hub", e.rel, e.links),
        ordinal = "hub " .. e.rel,
      }
    end
  elseif kind == "broken" then
    for _, e in ipairs(health.broken_list) do
      out[#out + 1] = {
        kind = "broken",
        path = e.path,
        rel = e.rel,
        lnum = e.lnum,
        target = e.target,
        display = string.format("%-9s %s:%d  -> %s", "broken", e.rel, e.lnum, e.target),
        ordinal = "broken " .. e.rel .. " " .. e.target,
      }
    end
  elseif kind == "orphans" then
    for _, e in ipairs(health.orphan_list) do
      out[#out + 1] = note_entry("orphan", e)
    end
  elseif kind == "unplaced" then
    for _, e in ipairs(health.unplaced_list) do
      out[#out + 1] = note_entry("unplaced", e)
    end
  elseif kind == "untagged" then
    for _, e in ipairs(health.untagged_list) do
      out[#out + 1] = note_entry("untagged", e)
    end
  elseif kind == "no-outbound" then
    for _, e in ipairs(health.no_out_list) do
      out[#out + 1] = note_entry("no out", e)
    end
  elseif kind == "stale" then
    for _, e in ipairs(health.stale_list) do
      out[#out + 1] = note_entry("stale", e)
    end
  end
  return out
end

local function kanban_entries(path)
  local kanban = require("note-manager.kanban")
  local data = board_data(path)
  local out = {}
  for _, card in ipairs(data.cards) do
    local c = card
    local suffix = ""
    if c.subtasks_total > 0 then
      suffix = string.format("  %d/%d", c.subtasks_done, c.subtasks_total)
    end
    out[#out + 1] = {
      kind = "kanban",
      path = c.path,
      lnum = c.lnum,
      priority = c.priority,
      display = string.format(
        "%-9s %s / %s  %s%s%s",
        "kanban",
        c.board,
        c.column,
        c.priority and "! " or "",
        c.text,
        suffix
      ),
      ordinal = "kanban " .. c.board .. " " .. c.column .. " " .. c.text,
      open = function()
        kanban.open(c.path, { col = c.col, row = c.row })
      end,
    }
  end
  table.sort(out, function(a, b)
    if a.priority ~= b.priority then
      return a.priority
    end
    return a.ordinal < b.ordinal
  end)
  return out
end

local function open_note(path, lnum)
  local kanban = require("note-manager.kanban")
  local buf = vim.api.nvim_get_current_buf()
  if
    kanban.is_open()
    and (buf == kanban.current_buffer() or vim.bo[buf].filetype == "note-manager-kanban")
  then
    kanban.close()
  end
  vim.cmd("hide edit " .. vim.fn.fnameescape(path))
  vim.api.nvim_win_set_cursor(0, { math.max(1, lnum or 1), 0 })
end

local function pick_entries(title, entries, opts)
  opts = opts or {}
  if #entries == 0 then
    vim.notify("note_manager: nothing to show", vim.log.levels.INFO)
    return
  end
  local ok, pickers = pcall(require, "telescope.pickers")
  if not ok then
    vim.notify("note_manager: telescope.nvim is required for :NoteTasks", vim.log.levels.ERROR)
    return
  end
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  local telescope_opts = opts.telescope or {}
  local sorter = (conf.generic_sorter or conf.file_sorter)(telescope_opts)

  pickers.new(telescope_opts, {
    prompt_title = title,
    finder = finders.new_table({
      results = entries,
      entry_maker = function(e)
        return {
          value = e,
          entry = e,
          ordinal = e.ordinal or e.rel or "",
          display = e.display or e.rel,
          path = e.path,
          lnum = e.lnum or 1,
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
          if sel.entry.open then
            sel.entry.open()
          else
            open_note(sel.entry.path, sel.entry.lnum)
          end
        end
      end)
      return true
    end,
  }):find()
end

local function category_items(root, bufnr)
  local m = M.metrics(root, bufnr)
  local h = m.health
  local items = {
    { kind = "review", label = ("Reviews (%d)"):format(m.review_count), count = m.review_count },
    { kind = "todo", label = ("Todo notes (%d)"):format(m.todo_count), count = m.todo_count },
    { kind = "inline", label = ("Inline tasks (%d)"):format(m.inline_count), count = m.inline_count },
  }
  for _, b in ipairs(m.kanban) do
    items[#items + 1] = {
      kind = "kanban",
      board = b.path,
      count = b.total,
      label = ("Kanban: %s (%d open, %d priority)"):format(b.name, b.total, b.priority),
    }
  end
  items[#items + 1] = {
    kind = "refs",
    label = ("Unextracted refs (%d)"):format(h.unextracted),
    count = h.unextracted,
  }
  items[#items + 1] = {
    kind = "splits",
    label = ("Split candidates (%d)"):format(h.split),
    count = h.split,
  }
  items[#items + 1] = {
    kind = "hubs",
    label = ("Hub candidates (%d)"):format(#h.auto_hub),
    count = #h.auto_hub,
  }
  items[#items + 1] = {
    kind = "broken",
    label = ("Broken links (%d)"):format(h.broken),
    count = h.broken,
  }
  items[#items + 1] = {
    kind = "orphans",
    label = ("Orphans (%d)"):format(h.orphans),
    count = h.orphans,
  }
  items[#items + 1] = {
    kind = "unplaced",
    label = ("Unplaced (%d)"):format(h.unplaced),
    count = h.unplaced,
  }
  items[#items + 1] = {
    kind = "untagged",
    label = ("Untagged (%d)"):format(h.untagged),
    count = h.untagged,
  }
  items[#items + 1] = {
    kind = "no-outbound",
    label = ("No outbound (%d)"):format(h.no_out),
    count = h.no_out,
  }
  items[#items + 1] = {
    kind = "stale",
    label = ("Stale (%d)"):format(h.stale),
    count = h.stale,
  }
  return items
end

---Category list with counts for the task menu (useful for tests/UI).
---@param root string
---@param bufnr integer|nil
---@return table[]
function M.categories(root, bufnr)
  return category_items(root, bufnr)
end

local function pick_category(root, item)
  if item.kind == "review" then
    require("note-manager.review").pick({ root = root, limit = 0 })
  elseif item.kind == "kanban" then
    pick_entries(
      "Kanban: " .. vim.fn.fnamemodify(item.board, ":t:r"),
      kanban_entries(item.board)
    )
  else
    pick_entries(item.label or item.kind, M.entries(root, item.kind))
  end
end

---Open the tasks menu, or a category directly.
---@param opts table|nil { root?, bufnr?, kind? }
function M.pick(opts)
  opts = opts or {}
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local root = opts.root or root_for(bufnr)
  local items = category_items(root, bufnr)

  if opts.kind and vim.trim(opts.kind) ~= "" then
    local aliases = {
      reviews = "review",
      todos = "todo",
      tasks = "inline",
      references = "refs",
      reference = "refs",
      splits = "splits",
      split = "splits",
      hubs = "hubs",
      hub = "hubs",
      orphan = "orphans",
      unplaced = "unplaced",
      untagged = "untagged",
      outbound = "no-outbound",
      ["no-outbound"] = "no-outbound",
      stale = "stale",
    }
    local kind = vim.trim(opts.kind):lower()
    kind = aliases[kind] or kind
    if kind == "kanban" then
      local boards = {}
      for _, item in ipairs(items) do
        if item.kind == "kanban" then
          boards[#boards + 1] = item
        end
      end
      if #boards == 0 then
        vim.notify("note_manager: no kanban board for this note", vim.log.levels.INFO)
      elseif #boards == 1 then
        pick_category(root, boards[1])
      else
        vim.ui.select(boards, {
          prompt = "Kanban board",
          format_item = function(item)
            return item.label
          end,
        }, function(item)
          if item then
            pick_category(root, item)
          end
        end)
      end
      return
    end
    for _, item in ipairs(items) do
      if item.kind == kind then
        pick_category(root, item)
        return
      end
    end
    vim.notify("note_manager: unknown task category: " .. kind, vim.log.levels.WARN)
    return
  end

  vim.ui.select(items, {
    prompt = "Tasks",
    format_item = function(item)
      return item.label
    end,
  }, function(item)
    if item then
      pick_category(root, item)
    end
  end)
end

---Virtual lines for the extended health block.
---@param root string
---@param bufnr integer|nil
---@return table[]
function M.lines(root, bufnr)
  local m = M.metrics(root, bufnr)
  local h = m.health
  local out = {
    { { "Things to do", "Title" } },
    {
      { "  reviews due    ", "Comment" },
      { tostring(m.review_count), "Number" },
      { "   todo notes  ", "Comment" },
      { tostring(m.todo_count), "Number" },
    },
    {
      { "  inline tasks   ", "Comment" },
      { tostring(m.inline_count), "Number" },
      { "   unextracted refs ", "Comment" },
      { tostring(h.unextracted), "Number" },
    },
    {
      { "  split cands    ", "Comment" },
      { tostring(h.split), "Number" },
      { "   hub candidates ", "Comment" },
      { tostring(#h.auto_hub), "Number" },
    },
  }
  if #m.kanban == 0 then
    out[#out + 1] = {
      { "  kanban        ", "Comment" },
      { "none linked", "Comment" },
    }
  else
    for _, b in ipairs(m.kanban) do
      out[#out + 1] = {
        { "  kanban " .. b.name .. " ", "Comment" },
        { tostring(b.total), "Number" },
        { " open", "Comment" },
        { " (" .. tostring(b.priority) .. "p)", "Comment" },
      }
    end
  end
  out[#out + 1] = { { "Vault health", "Title" } }
  out[#out + 1] = {
    { "  orphans        ", "Comment" },
    { tostring(h.orphans), "Number" },
    { "   unplaced  ", "Comment" },
    { tostring(h.unplaced), "Number" },
  }
  out[#out + 1] = {
    { "  no outbound    ", "Comment" },
    { tostring(h.no_out), "Number" },
    { "   untagged  ", "Comment" },
    { tostring(h.untagged), "Number" },
  }
  out[#out + 1] = {
    { "  broken targets ", "Comment" },
    { tostring(h.broken), "Number" },
    { "   stale     ", "Comment" },
    { tostring(h.stale), "Number" },
  }
  local top = config().health_top or 5
  if #h.auto_hub > 0 then
    out[#out + 1] = { { "Auto-hub candidates — tag them #index?", "Comment" } }
    for i = 1, math.min(top, #h.auto_hub) do
      local c = h.auto_hub[i]
      out[#out + 1] = {
        { "  " .. vim.fn.fnamemodify(c.rel, ":t:r"), "NoteManagerLink" },
        { "  " .. c.rel, "Comment" },
        { "  (" .. c.links .. ")", "Number" },
      }
    end
  end
  return out
end

return M

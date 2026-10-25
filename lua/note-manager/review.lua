-- Spaced-repetition review queue.
--
-- Every note is a review candidate (any note is "fleeting"), except those
-- tagged `#complete` or `#index` (config `review_exclude_tags`). A note with no
-- `due` is due now; after a review the `due`/`interval`/`reps` frontmatter keys
-- schedule it forward.
local M = {}

local function config()
  return require("note-manager.config").get()
end

---Today's date as a string (config `review_date_format`).
---@return string
function M.today()
  return os.date(config().review_date_format or "%Y-%m-%d")
end

local function has_tag(item, excludes)
  for _, t in ipairs(item.data.tags or {}) do
    local lt = t:lower()
    for _, ex in ipairs(excludes) do
      if ex ~= "" and lt:sub(1, #ex) == ex then
        return true
      end
    end
  end
  return false
end

---Notes due for review, oldest-due first.
---@param root string
---@param opts table|nil { limit }
---@return table[]
function M.due_notes(root, opts)
  opts = opts or {}
  local sources = require("note-manager.sources.files")
  local exclude = {}
  for _, t in ipairs(config().review_exclude_tags or {}) do
    exclude[#exclude + 1] = t:lower()
  end
  if config().todo_tag and config().todo_tag ~= "" then
    exclude[#exclude + 1] = config().todo_tag:lower()
  end
  local today = M.today()

  local _, items = sources.get({ root = root })
  local out = {}
  for _, item in ipairs(items) do
    local rel = item.data.rel
    if not sources.hidden(rel, item.data.tags) and not has_tag(item, exclude) then
      local due = item.data.props and item.data.props.due
      if type(due) == "table" then
        due = due[1]
      end
      if due == nil or due == "" or due <= today then
        out[#out + 1] = { rel = rel, path = item.data.path, due = due or "" }
      end
    end
  end

  table.sort(out, function(a, b)
    if a.due ~= b.due then
      if a.due == "" then
        return true
      elseif b.due == "" then
        return false
      end
      return a.due < b.due
    end
    return a.rel < b.rel
  end)

  local limit = opts.limit or config().review_picker_limit or 10
  if limit and limit > 0 and #out > limit then
    local trimmed = {}
    for i = 1, limit do
      trimmed[i] = out[i]
    end
    out = trimmed
  end
  return out
end

local function invalidate()
  require("note-manager.complete").invalidate()
  require("note-manager.maps").invalidate()
  require("note-manager.health").invalidate()
  require("note-manager.tasks").invalidate()
end

local function save(bufnr)
  if vim.bo[bufnr].modified then
    vim.api.nvim_buf_call(bufnr, function()
      pcall(vim.cmd, "silent write")
    end)
  end
end

---Mark the current note complete (reject): add the `complete` tag.
---@param bufnr integer|nil
---@return boolean
function M.complete(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local tag = (config().review_exclude_tags or { "complete" })[1] or "complete"
  local frontmatter = require("note-manager.frontmatter")
  local changed = false
  if config().todo_tag and config().todo_tag ~= "" then
    changed = frontmatter.remove_tag(bufnr, config().todo_tag) or changed
  end
  changed = frontmatter.add_tag(bufnr, tag) or changed
  if changed then
    save(bufnr)
  end
  invalidate()
  vim.notify("note_manager: marked #" .. tag)
  return true
end

---Toggle the todo tag on a note. Adding it clears `complete`.
---@param bufnr integer|nil
---@return boolean
function M.todo(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    vim.notify("note_manager: current buffer has no file", vim.log.levels.WARN)
    return false
  end
  local tag = config().todo_tag or "todo"
  local complete = (config().review_exclude_tags or { "complete" })[1] or "complete"
  local tags = require("note-manager.tags")
  local metadata = require("note-manager.metadata")
  local frontmatter = require("note-manager.frontmatter")
  local wanted = tags.normalize(tag)
  local has_todo = false
  for _, t in ipairs(metadata.read(path).tags or {}) do
    if tags.normalize(t) == wanted then
      has_todo = true
      break
    end
  end

  local changed = false
  if has_todo then
    changed = frontmatter.remove_tag(bufnr, tag)
    vim.notify("note_manager: cleared #" .. tag)
  else
    if complete ~= "" then
      changed = frontmatter.remove_tag(bufnr, complete) or changed
    end
    changed = frontmatter.add_tag(bufnr, tag) or changed
    vim.notify("note_manager: marked #" .. tag)
  end
  if changed then
    save(bufnr)
  end
  invalidate()
  return true
end

---Rate the current note and schedule its next review.
---@param rating string "hard" | "medium" | "easy" | "complete"
---@param bufnr integer|nil
---@return boolean
function M.rate(rating, bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  rating = (rating or ""):lower()
  if rating == "complete" then
    return M.complete(bufnr)
  end

  local days = (config().review_intervals or {})[rating]
  if not days then
    vim.notify("note_manager: unknown rating '" .. rating .. "' (hard|medium|easy|complete)", vim.log.levels.WARN)
    return false
  end

  local frontmatter = require("note-manager.frontmatter")
  local reps = tonumber(frontmatter.get(bufnr, "reps") or "") or 0
  local due = os.date(config().review_date_format or "%Y-%m-%d", os.time() + days * 86400)
  frontmatter.set(bufnr, "due", due)
  frontmatter.set(bufnr, "interval", days)
  frontmatter.set(bufnr, "reps", reps + 1)
  save(bufnr)
  invalidate()
  vim.notify(("note_manager: reviewed (%s) — due %s"):format(rating, due))
  return true
end

local function open(path, mode)
  local p = vim.fn.fnameescape(path)
  if mode == "split" then
    vim.cmd("split " .. p)
  elseif mode == "vsplit" then
    vim.cmd("vsplit " .. p)
  elseif mode == "tab" then
    vim.cmd("tabedit " .. p)
  else
    vim.cmd("edit " .. p)
  end
end

---Open the review picker (up to `review_picker_limit` due notes).
---@param opts table|nil { root, limit, telescope }
function M.pick(opts)
  opts = opts or {}
  local maps = require("note-manager.maps")
  local root = opts.root or maps.root_for(vim.api.nvim_get_current_buf())
  local entries = M.due_notes(root, { limit = opts.limit })
  if #entries == 0 then
    vim.notify("note_manager: nothing due for review", vim.log.levels.INFO)
    return
  end

  local ok, pickers = pcall(require, "telescope.pickers")
  if not ok then
    vim.notify("note_manager: telescope.nvim is required for :NoteReview", vim.log.levels.ERROR)
    return
  end
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")

  local telescope_opts = opts.telescope or {}
  local sorter = (conf.generic_sorter or conf.file_sorter)(telescope_opts)
  local mode = config().open_in or "edit"

  pickers.new(telescope_opts, {
    prompt_title = "Review",
    finder = finders.new_table({
      results = entries,
      entry_maker = function(e)
        return {
          value = e,
          entry = e,
          ordinal = e.rel,
          display = string.format("%-10s  %s", e.due ~= "" and e.due or "new", e.rel),
          path = e.path,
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
          open(sel.entry.path, mode)
        end
      end)
      return true
    end,
  }):find()
end

return M

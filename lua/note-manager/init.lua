-- note_manager: an Obsidian replacement for Neovim, built one feature at a time.
--
-- v0.1 exposes a git-aware, telescope-powered fuzzy Markdown file finder.
local M = {}

M.config = require("note-manager.config")

---`resolve_image_path` for image.nvim's markdown integration. Wire it up with:
---  require("image").setup({ integrations = { markdown = {
---    resolve_image_path = require("note-manager").image_resolve } } })
M.image_resolve = require("note-manager.images").resolve

---Configure the plugin.
---@param opts table|nil
---@return table resolved options
function M.setup(opts)
  local config = M.config.setup(opts)
  require("note-manager.render").setup()
  require("note-manager.render").refresh()
  require("note-manager.complete").setup()
  require("note-manager.cmp").register()
  require("note-manager.history").setup()
  require("note-manager.dashboard").setup()
  require("note-manager.breadcrumb").setup()
  require("note-manager.props").setup()
  M._did_setup = true
  return config
end

local function ensure_setup()
  if not M._did_setup then
    M.setup({})
  end
end

---Save the buffer (when changed) and refresh the vault caches.
local function after_edit(bufnr, changed)
  if changed and vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].modified then
    vim.api.nvim_buf_call(bufnr, function()
      pcall(vim.cmd, "silent write")
    end)
  end
  require("note-manager.complete").invalidate()
  require("note-manager.maps").invalidate()
  require("note-manager.health").invalidate()
  require("note-manager.tasks").invalidate()
end

---Print the frontmatter metadata parsed for a file (default: current buffer).
---@param path string|nil
---@return table { aliases = string[], tags = string[] }
function M.debug_metadata(path)
  path = path or vim.api.nvim_buf_get_name(0)
  if path == "" then
    vim.notify("note_manager: current buffer has no file", vim.log.levels.WARN)
    return { aliases = {}, tags = {} }
  end
  local config = M.config.get()
  local meta = require("note-manager.metadata").read(path, {
    alias_keys = config.alias_keys,
    tag_keys = config.tag_keys,
    max_lines = config.frontmatter_max_lines,
  })
  vim.notify(
    string.format("%s\naliases: %s\ntags: %s", path, vim.inspect(meta.aliases), vim.inspect(meta.tags))
  )
  return meta
end

---Register the plugin's user commands. Safe to call multiple times.
function M.register_commands()
  if vim.g.note_manager_commands_registered then
    return
  end
  vim.g.note_manager_commands_registered = true

  vim.api.nvim_create_user_command("NoteFind", function(cmd)
    require("note-manager").find_files({
      root = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", complete = "dir", desc = "Fuzzy find markdown files (optionally in a directory)" })

  vim.api.nvim_create_user_command("NoteMetadata", function()
    require("note-manager").debug_metadata()
  end, { desc = "Show the current note's frontmatter aliases and tags" })

  vim.api.nvim_create_user_command("NoteOpenLink", function(cmd)
    require("note-manager").open_link({
      target = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Open the [[wikilink]] under the cursor" })

  vim.api.nvim_create_user_command("NoteLinks", function()
    require("note-manager").pick_links()
  end, { desc = "Pick a [[link]] from the current file (telescope)" })

  vim.api.nvim_create_user_command("NoteBacklinks", function()
    require("note-manager").backlinks()
  end, { desc = "Pick a backlink to the current note (telescope)" })

  vim.api.nvim_create_user_command("NoteCacheClear", function()
    require("note-manager").cache_clear()
  end, { desc = "Clear the note_manager vault cache" })

  vim.api.nvim_create_user_command("NoteRename", function(cmd)
    require("note-manager").rename({
      new_name = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Rename the current note and relink references" })

  vim.api.nvim_create_user_command("NoteNew", function(cmd)
    require("note-manager").new_note({
      name = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Create a new note in the current folder" })

  vim.api.nvim_create_user_command("NoteLink", function(cmd)
    require("note-manager").link({ visual = (cmd.range or 0) >= 1 })
  end, { range = true, desc = "Turn the selection into a [[wikilink]]" })

  vim.api.nvim_create_user_command("NoteExtract", function(cmd)
    require("note-manager").extract({ visual = (cmd.range or 0) >= 1 })
  end, { range = true, desc = "Extract a heading/selection into its own note" })

  vim.api.nvim_create_user_command("NoteUnfold", function(cmd)
    require("note-manager").unfold({
      root = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", complete = "dir", desc = "Unfold the [[link]] under the cursor into this note" })

  vim.api.nvim_create_user_command("NotePasteImage", function(cmd)
    require("note-manager").paste_image({
      name = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Paste a clipboard image and insert an embed" })

  vim.api.nvim_create_user_command("NoteRecent", function(cmd)
    require("note-manager").recent({
      limit = tonumber(cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Pick from recently viewed/edited notes" })

  vim.api.nvim_create_user_command("NoteHistoryClear", function()
    require("note-manager").history_clear()
  end, { desc = "Clear the note_manager view history" })

  vim.api.nvim_create_user_command("NoteMaps", function()
    require("note-manager").maps()
  end, { desc = "Pick from the parent index notes of the current note" })

  vim.api.nvim_create_user_command("NoteReview", function(cmd)
    require("note-manager").review({
      limit = tonumber(cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Pick a note that is due for review" })

  vim.api.nvim_create_user_command("NoteRate", function(cmd)
    require("note-manager").rate(cmd.args)
  end, {
    nargs = 1,
    complete = function()
      return { "hard", "medium", "easy", "complete" }
    end,
    desc = "Schedule the current note (hard|medium|easy|complete)",
  })

  vim.api.nvim_create_user_command("NoteRemove", function(cmd)
    require("note-manager").remove({ force = cmd.bang })
  end, { bang = true, desc = "Delete the current note and update the cache" })

  vim.api.nvim_create_user_command("NoteTag", function(cmd)
    require("note-manager").tag(cmd.args, true)
  end, { nargs = 1, desc = "Add a tag to the current note" })

  vim.api.nvim_create_user_command("NoteUntag", function(cmd)
    require("note-manager").tag(cmd.args, false)
  end, { nargs = 1, desc = "Remove a tag from the current note" })

  vim.api.nvim_create_user_command("NoteRetag", function(cmd)
    if #cmd.fargs ~= 2 then
      vim.notify("note_manager: usage :NoteRetag <old> <new>", vim.log.levels.WARN)
      return
    end
    require("note-manager").retag(cmd.fargs[1], cmd.fargs[2])
  end, { nargs = "+", desc = "Replace a tag on the current note (old new)" })

  vim.api.nvim_create_user_command("NoteAtomic", function(cmd)
    require("note-manager").atomic({
      title = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Promote the current note to an atomic note" })

  vim.api.nvim_create_user_command("NoteKanban", function()
    require("note-manager").kanban()
  end, { desc = "Open the kanban board for the current note" })

  vim.api.nvim_create_user_command("NoteKanbanNew", function(cmd)
    require("note-manager").kanban_new({
      name = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Create a kanban board linked to the current note" })

  vim.api.nvim_create_user_command("NoteKanbanChild", function(cmd)
    require("note-manager").kanban_child({
      name = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Create a child kanban board from the card on this line" })

  vim.api.nvim_create_user_command("NoteTodo", function()
    require("note-manager").todo()
  end, { desc = "Toggle the todo tag on the current note" })

  vim.api.nvim_create_user_command("NoteTasks", function(cmd)
    require("note-manager").tasks({
      kind = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Open the actionable task queue" })

  vim.api.nvim_create_user_command("NoteDrawingOpen", function(cmd)
    require("note-manager").drawing_open({
      name = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Open or create the drawing source under the cursor" })

  vim.api.nvim_create_user_command("NoteDrawingRender", function(cmd)
    require("note-manager").drawing_render({
      name = (cmd.args ~= "" and cmd.args) or nil,
    })
  end, { nargs = "?", desc = "Render the drawing under the cursor" })
end

---Fuzzy-find markdown files. Pass `opts.root` to search a specific directory
---instead of the current project.
---@param opts table|nil { root, title, open_in, telescope }
function M.find_files(opts)
  ensure_setup()
  opts = opts or {}

  local source_opts
  if opts.root and opts.root ~= "" then
    source_opts = { root = vim.fn.expand(opts.root) }
  end

  local root, items = require("note-manager.sources.files").get(source_opts)
  return require("note-manager.telescope").find_files(root, items, opts)
end

---Open the [[wikilink]] under the cursor (or `opts.target`).
---@param opts table|nil { target, root, create_missing }
function M.open_link(opts)
  ensure_setup()
  return require("note-manager.links").follow(opts or {})
end

---Telescope picker of the [[wikilinks]] in the current file.
---@param opts table|nil { telescope }
function M.pick_links(opts)
  ensure_setup()
  opts = opts or {}

  local links = require("note-manager.links")
  local bufnr = vim.api.nvim_get_current_buf()
  local entries = links.links_in_buffer(bufnr)
  if #entries == 0 then
    vim.notify("note_manager: no [[links]] in this file", vim.log.levels.WARN)
    return
  end

  local ok, pickers = pcall(require, "telescope.pickers")
  if not ok then
    vim.notify("note_manager: telescope.nvim is required for :NoteLinks", vim.log.levels.ERROR)
    return
  end
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")

  local path = vim.api.nvim_buf_get_name(bufnr)
  local ctx = links.context(bufnr, opts.root)
  local index = require("note-manager.index")

  -- Resolve each link so the preview shows the linked note, at its heading.
  for _, link in ipairs(entries) do
    link._preview_path = path
    link._preview_lnum = link.lnum
    if link.file == "" then
      local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      link._preview_lnum = links.target_line(lines, link) or link.lnum
    else
      local candidates = index.resolve(ctx.index, link.file, ctx.current_dir)
      if #candidates == 1 then
        link._preview_path = candidates[1]
        local okf, lines = pcall(vim.fn.readfile, candidates[1])
        link._preview_lnum = okf and links.target_line(lines, link) or nil
      end
    end
  end

  local telescope_opts = opts.telescope or {}
  local sorter = (conf.generic_sorter or conf.file_sorter)(telescope_opts)

  pickers.new(telescope_opts, {
    prompt_title = "Links in " .. vim.fn.fnamemodify(path, ":t"),
    finder = finders.new_table({
      results = entries,
      entry_maker = function(link)
        return {
          value = link,
          link = link,
          ordinal = (link.file or "") .. " " .. (link.display or "") .. " " .. (link.body_raw or ""),
          display = string.format("%4d  %s", link.lnum, links.link_text(link)),
          path = link._preview_path,
          lnum = link._preview_lnum,
        }
      end,
    }),
    sorter = sorter,
    previewer = require("note-manager.preview").note_previewer(telescope_opts)
      or conf.grep_previewer(telescope_opts),
    attach_mappings = function(prompt_bufnr)
      actions.select_default:replace(function()
        local entry = action_state.get_selected_entry()
        actions.close(prompt_bufnr)
        if entry and entry.link then
          links.follow_link(entry.link, { bufnr = bufnr, root = opts.root })
        end
      end)
      return true
    end,
  }):find()
end

---Telescope picker of backlinks (and unlinked mentions) for the current note.
---@param opts table|nil { root, telescope }
function M.backlinks(opts)
  ensure_setup()
  opts = opts or {}

  local backlinks = require("note-manager.backlinks")
  local bufnr = vim.api.nvim_get_current_buf()
  local entries = backlinks.find(bufnr, { root = opts.root })
  if #entries == 0 then
    vim.notify("note_manager: no backlinks found", vim.log.levels.INFO)
    return
  end

  local ok, pickers = pcall(require, "telescope.pickers")
  if not ok then
    vim.notify("note_manager: telescope.nvim is required for :NoteBacklinks", vim.log.levels.ERROR)
    return
  end
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  local config = require("note-manager.config").get()

  local telescope_opts = opts.telescope or {}
  local sorter = (conf.generic_sorter or conf.file_sorter)(telescope_opts)

  local function open_at(entry)
    local p = vim.fn.fnameescape(entry.path)
    local mode = config.open_in or "edit"
    if mode == "split" then
      vim.cmd("split " .. p)
    elseif mode == "vsplit" then
      vim.cmd("vsplit " .. p)
    elseif mode == "tab" then
      vim.cmd("tabedit " .. p)
    else
      vim.cmd("edit " .. p)
    end
    pcall(vim.api.nvim_win_set_cursor, 0, { entry.lnum, 0 })
    pcall(vim.cmd, "normal! zz")
  end

  pickers.new(telescope_opts, {
    prompt_title = "Backlinks",
    finder = finders.new_table({
      results = entries,
      entry_maker = function(e)
        local suffix = e.count > 1 and string.format("  (+%d more)", e.count - 1) or ""
        return {
          value = e,
          entry = e,
          ordinal = e.search or (e.rel .. " " .. e.text),
          display = string.format(
            "%s:%d  [%s]  %s%s",
            e.rel,
            e.lnum,
            e.kind,
            vim.trim(e.text),
            suffix
          ),
          path = e.path,
          lnum = e.lnum,
        }
      end,
    }),
    sorter = sorter,
    previewer = require("note-manager.preview").note_previewer(telescope_opts)
      or conf.grep_previewer(telescope_opts),
    attach_mappings = function(prompt_bufnr)
      actions.select_default:replace(function()
        local sel = action_state.get_selected_entry()
        actions.close(prompt_bufnr)
        if sel and sel.entry then
          open_at(sel.entry)
        end
      end)
      return true
    end,
  }):find()
end

---Clear the vault cache (rebuilt on next use).
---@param opts table|nil { root }
function M.cache_clear(opts)
  opts = opts or {}
  local root = opts.root
  if not root then
    root = require("note-manager.git").root() or vim.fn.getcwd()
  end
  require("note-manager.cache").clear(root)
  require("note-manager.complete").invalidate()
  require("note-manager.tasks").invalidate()
  vim.notify("note_manager: vault cache cleared")
end

---Rename the current note (or `opts.path`) and relink references to it.
---Prompts for the new name unless `opts.new_name` is given.
---@param opts table|nil { new_name?, path?, root? }
function M.rename(opts)
  ensure_setup()
  opts = opts or {}

  local path = opts.path or vim.api.nvim_buf_get_name(0)
  if path == "" then
    vim.notify("note_manager: no file to rename", vim.log.levels.WARN)
    return
  end

  local function perform(name)
    if not name or vim.trim(name) == "" then
      return
    end
    require("note-manager.rename").rename({
      path = path,
      new_name = name,
      root = opts.root,
    })
  end

  if opts.new_name and opts.new_name ~= "" then
    perform(opts.new_name)
  else
    local default = (path:match("([^/]+)$") or path):gsub("%.[^%.]+$", "")
    vim.ui.input({ prompt = "Rename note to: ", default = default }, perform)
  end
end

---Create a new note (prompting for the name when `opts.name` is absent).
---@param opts table|nil { name?, template?, dir?, root? }
function M.new_note(opts)
  ensure_setup()
  opts = opts or {}

  local function perform(name)
    if not name or vim.trim(name) == "" then
      return
    end
    require("note-manager.notes").create({
      name = name,
      root = opts.root,
      dir = opts.dir,
      template = opts.template,
    })
  end

  if opts.name and opts.name ~= "" then
    perform(opts.name)
  else
    vim.ui.input({ prompt = "New note name: " }, perform)
  end
end

---Turn the visual selection (or the word under the cursor) into a [[wikilink]].
---@param opts table|nil { visual = boolean }
function M.link(opts)
  ensure_setup()
  return require("note-manager.linkify").create((opts or {}).visual == true)
end

---Extract the heading at the cursor (normal) or the visual selection (visual)
---into its own note.
---@param opts table|nil { visual = boolean }
function M.extract(opts)
  ensure_setup()
  opts = opts or {}
  local extract = require("note-manager.extract")

  if opts.visual then
    vim.ui.input({ prompt = "Extract to note: " }, function(name)
      if name and vim.trim(name) ~= "" then
        extract.selection(name)
      end
    end)
    return
  end
  return extract.header()
end

---Unfold the [[link]] under the cursor into the current file as a heading
---section, applying the link's level to the inserted content. The linked note
---is deleted (moved back in).
---@param opts table|nil { root }
function M.unfold(opts)
  ensure_setup()
  return require("note-manager.unfold").unfold(opts or {})
end

---Paste a clipboard image into the vault and insert `![[name.ext]]`. Prompts
---for a name unless `opts.name` is given.
---@param opts table|nil { name?, dir?, command? }
function M.paste_image(opts)
  ensure_setup()
  return require("note-manager.paste").paste(opts or {})
end

---Open the frecency-ranked recently viewed/edited notes picker.
---@param opts table|nil { root?, limit? }
function M.recent(opts)
  ensure_setup()
  return require("note-manager.recent").pick(opts or {})
end

---Clear the vault's note history.
---@param opts table|nil { root? }
function M.history_clear(opts)
  ensure_setup()
  opts = opts or {}
  local history = require("note-manager.history")
  local root = opts.root or history.root_for(vim.api.nvim_get_current_buf())
  history.clear(root)
  require("note-manager.dashboard").refresh()
  vim.notify("note_manager: note history cleared")
end

---Open the maps (parent index) picker for the current note.
---@param opts table|nil { telescope }
function M.maps(opts)
  ensure_setup()
  return require("note-manager.maps").pick(opts or {})
end

---Open the review queue picker (notes due for spaced repetition).
---@param opts table|nil { root, limit, telescope }
function M.review(opts)
  ensure_setup()
  return require("note-manager.review").pick(opts or {})
end

---Schedule the current note: hard | medium | easy | complete.
---@param rating string
function M.rate(rating)
  ensure_setup()
  return require("note-manager.review").rate(rating)
end

---Delete the current note's file and purge it from the caches.
---@param opts table|nil { force? }
function M.remove(opts)
  ensure_setup()
  return require("note-manager.remove").remove(opts or {})
end

---Add (`add = true`) or remove a tag on the current note.
---@param tag string
---@param add boolean
function M.tag(tag, add)
  ensure_setup()
  tag = vim.trim(tag or "")
  if tag == "" then
    return
  end
  local fm = require("note-manager.frontmatter")
  local bufnr = vim.api.nvim_get_current_buf()
  local changed = add and fm.add_tag(bufnr, tag) or fm.remove_tag(bufnr, tag)
  after_edit(bufnr, changed)
  vim.notify(("note_manager: %s #%s"):format(add and "tagged" or "untagged", tag))
end

---Replace a tag on the current note.
---@param old string
---@param new string
function M.retag(old, new)
  ensure_setup()
  old, new = vim.trim(old or ""), vim.trim(new or "")
  if old == "" or new == "" then
    return
  end
  local bufnr = vim.api.nvim_get_current_buf()
  local changed = require("note-manager.frontmatter").rename_tag(bufnr, old, new)
  after_edit(bufnr, changed)
  vim.notify(("note_manager: retagged #%s -> #%s"):format(old, new))
end

---Promote the current note to an atomic note: prompt for a claim title, rename
---the note to it, and tag it `atomic_tag`.
---@param opts table|nil { title? }
function M.atomic(opts)
  ensure_setup()
  opts = opts or {}
  local bufnr = vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    vim.notify("note_manager: current buffer has no file", vim.log.levels.WARN)
    return
  end
  local atomic_tag = M.config.get().atomic_tag or "atomic"
  local stem = (path:match("([^/]+)$") or path):gsub("%.[^%.]+$", "")

  local function perform(title)
    title = vim.trim(title or "")
    if title == "" then
      return
    end
    if title ~= stem then
      require("note-manager.rename").rename({ path = path, new_name = title })
    end
    local b = vim.api.nvim_get_current_buf()
    require("note-manager.frontmatter").add_tag(b, atomic_tag)
    after_edit(b, true)
    vim.notify("note_manager: atomic — " .. title)
  end

  if opts.title and opts.title ~= "" then
    perform(opts.title)
  else
    vim.ui.input({ prompt = "Atomic title (a claim): ", default = stem }, function(input)
      if input and vim.trim(input) ~= "" then
        perform(input)
      end
    end)
  end
end

---Open the kanban board for the current note (linked board → nearest
---Kanban.md → picker of `#kanban` boards).
---@param opts table|nil { root?, telescope? }
function M.kanban(opts)
  ensure_setup()
  local kanban = require("note-manager.kanban")
  local open_path = kanban.is_open() and kanban.current_path() or nil
  local path = kanban.resolve()
  if open_path and (not path or path == open_path) then
    kanban.focus()
    return open_path
  end
  if path then
    kanban.open(path)
    return path
  end
  kanban.pick(opts or {})
  return nil
end

---Create a kanban board linked from the current note, then open it.
---@param opts table|nil { name? }
function M.kanban_new(opts)
  ensure_setup()
  local kanban = require("note-manager.kanban")
  local path = kanban.create({ name = (opts or {}).name })
  if path then
    kanban.open(path)
  end
  return path
end

---Create a child board from the card on the cursor line, then open it.
---@param opts table|nil { name? }
function M.kanban_child(opts)
  ensure_setup()
  local kanban = require("note-manager.kanban")
  local path = kanban.child({ name = (opts or {}).name })
  if path then
    kanban.open(path)
  end
  return path
end

---Toggle the todo tag on the current note.
---@param opts table|nil { bufnr? }
---@return boolean
function M.todo(opts)
  ensure_setup()
  return require("note-manager.review").todo((opts or {}).bufnr)
end

---Open the actionable task queue.
---@param opts table|nil { root?, bufnr?, kind? }
function M.tasks(opts)
  ensure_setup()
  return require("note-manager.tasks").pick(opts or {})
end

---Open or create the drawing source under the cursor.
---@param opts table|nil { name?, bufnr? }
---@return string|nil source
function M.drawing_open(opts)
  ensure_setup()
  return require("note-manager.drawings").open(opts or {})
end

---Force-render the drawing under the cursor.
---@param opts table|nil { name?, bufnr? }
---@return string|nil render
function M.drawing_render(opts)
  ensure_setup()
  return require("note-manager.drawings").render(opts or {})
end

-- Register commands as soon as the module is required, so that a
-- module-only install (e.g. a symlink of just lua/note-manager)
-- still gets :NoteFind without plugin/ being on 'runtimepath'.
M.register_commands()
require("note-manager.render").setup()
require("note-manager.complete").setup()
require("note-manager.cmp").register()
require("note-manager.history").setup()
require("note-manager.dashboard").setup()
require("note-manager.breadcrumb").setup()
require("note-manager.props").setup()
require("note-manager.tasks").setup()
require("note-manager.drawings").setup()

return M
-- Verifies the telescope integration without telescope installed, by stubbing
-- the telescope modules it requires.
local T = _G.NMTEST

local function stub_telescope(captured)
  package.loaded["telescope.pickers"] = {
    new = function(opts, pconf)
      captured.opts = opts
      captured.pconf = pconf
      return {
        find = function()
          captured.found = true
        end,
      }
    end,
  }
  package.loaded["telescope.finders"] = {
    new_table = function(tconf)
      captured.table = tconf
      return { __table = true }
    end,
  }
  package.loaded["telescope.config"] = {
    values = {
      file_sorter = function()
        return {
          scoring_function = function()
            return 1
          end,
          highlighter = function()
            return {}
          end,
        }
      end,
      file_previewer = function()
        return { __previewer = true }
      end,
      generic_sorter = function()
        return { __generic_sorter = true }
      end,
      grep_previewer = function()
        return { __grep_previewer = true }
      end,
    },
  }
  local function action()
    return { replace = function() end }
  end
  package.loaded["telescope.actions"] = {
    select_default = action(),
    select_horizontal = action(),
    select_vertical = action(),
    select_tab = action(),
    preview_scrolling_up = { __preview = "up" },
    preview_scrolling_down = { __preview = "down" },
    close = function() end,
  }
  package.loaded["telescope.actions.state"] = {
    get_selected_entry = function()
      return nil
    end,
  }
end

T.test("telescope finder is built from the markdown items", function()
  local captured = {}
  stub_telescope(captured)

  local items = {
    { text = "a.md", display = "a.md", data = { path = "/vault/a.md" } },
    { text = "sub/b.md", display = "sub/b.md", data = { path = "/vault/sub/b.md" } },
  }
  require("note-manager.telescope").find_files("/vault", items, {})

  T.eq(captured.opts.cwd, "/vault")
  T.truthy(captured.pconf, "picker config")
  T.truthy(captured.pconf.attach_mappings, "attach_mappings set")
  T.truthy(captured.pconf.finder, "finder set")
  T.truthy(captured.found, "picker.find() called")

  local paths = {}
  for _, r in ipairs(captured.table.results) do
    paths[#paths + 1] = r.path
  end
  T.eq(paths, { "/vault/a.md", "/vault/sub/b.md" })

  -- entry_maker produces a telescope entry with a relative display
  local entry = captured.table.entry_maker({
    path = "/vault/sub/b.md",
    rel = "sub/b.md",
    aliases = {},
  })
  T.eq(entry.value, "/vault/sub/b.md")
  T.eq(entry.path, "/vault/sub/b.md")
  T.eq(entry.ordinal, "sub/b.md")
end)

T.test("telescope options are merged from config", function()
  local captured = {}
  stub_telescope(captured)
  require("note-manager.config").setup({ telescope = { sorting_strategy = "ascending" } })
  require("note-manager.telescope").find_files("/vault", {
    { text = "a.md", display = "a.md", data = { path = "/vault/a.md" } },
  }, {})
  T.eq(captured.opts.sorting_strategy, "ascending")
  T.eq(captured.opts.cwd, "/vault")
  require("note-manager.config").setup({})
end)

T.test("attach_mappings binds C-h/C-t to preview scrolling", function()
  local captured = {}
  stub_telescope(captured)
  require("note-manager.telescope").find_files("/vault", {
    { text = "a.md", display = "a.md", data = { path = "/vault/a.md" } },
  }, {})

  local bound = {}
  local function fake_map(mode, lhs, rhs)
    bound[mode .. ":" .. lhs] = rhs
  end
  local ok = captured.pconf.attach_mappings("bufnr", fake_map)
  T.truthy(ok, "attach_mappings returns true")

  local actions = require("telescope.actions")
  T.truthy(bound["i:<C-h>"] == actions.preview_scrolling_down, "<C-h> -> preview down")
  T.truthy(bound["i:<C-t>"] == actions.preview_scrolling_up, "<C-t> -> preview up")
end)

T.test("aliases are added to the search ordinal and shown", function()
  local captured = {}
  stub_telescope(captured)
  require("note-manager.config").setup({ show_aliases = true })

  require("note-manager.telescope").find_files("/vault", {
    {
      text = "note.md",
      display = "note.md",
      data = { path = "/vault/note.md", rel = "note.md", aliases = { "Zettelkasten", "Card Index" } },
    },
  }, {})

  local entry = captured.table.entry_maker(captured.table.results[1])
  T.eq(entry.value, "/vault/note.md")
  T.truthy(entry.ordinal:find("note.md", 1, true), "rel in ordinal")
  T.truthy(entry.ordinal:find("Zettelkasten", 1, true), "alias in ordinal")
  T.truthy(entry.ordinal:find("Card Index", 1, true), "alias in ordinal")
  T.truthy(entry.display:find("Zettelkasten", 1, true), "alias in display")

  require("note-manager.config").setup({})
end)

T.test("show_aliases=false hides them but keeps them matchable", function()
  local captured = {}
  stub_telescope(captured)
  require("note-manager.config").setup({ show_aliases = false })

  require("note-manager.telescope").find_files("/vault", {
    {
      text = "note.md",
      display = "note.md",
      data = { path = "/vault/note.md", rel = "note.md", aliases = { "Zettelkasten" } },
    },
  }, {})

  local entry = captured.table.entry_maker(captured.table.results[1])
  T.falsy(entry.display:find("Zettelkasten", 1, true), "alias hidden from display")
  T.truthy(entry.ordinal:find("Zettelkasten", 1, true), "alias still matchable")

  require("note-manager.config").setup({})
end)

T.test("sorter filters by #tag via filter_function and disables discard", function()
  local captured = {}
  stub_telescope(captured)

  require("note-manager.telescope").find_files("/vault", {
    {
      text = "a.md",
      display = "a.md",
      data = { path = "/vault/a.md", rel = "a.md", tags = { "music/analysis", "todo" } },
    },
  }, {})

  local sorter = captured.pconf.sorter
  T.truthy(sorter and sorter.filter_function, "filter_function installed")
  T.eq(sorter.discard, false, "discard disabled (tag filter is non-monotonic)")

  local function filter(prompt, entry)
    return sorter.filter_function(sorter, prompt, entry, nil, nil)
  end

  local entry = { ordinal = "a.md", tags = { "music/analysis", "todo" } }

  local score, text = filter("#music", entry)
  T.truthy(score ~= -1, "subtag matches")
  T.eq(text, "", "tag stripped from the text prompt")

  local _, text2 = filter("#music foo", entry)
  T.eq(text2, "foo", "text kept after tags are stripped")

  T.eq((filter("#music/analysis", entry)), 0, "exact tag matches")
  T.eq((filter("#mus", entry)), 0, "partial tag prefix matches")
  T.eq((filter("#music #todo", entry)), 0, "AND of tags matches")
  T.eq((filter("#other", entry)), -1, "unknown tag filters out")
  T.eq((filter("#music #other", entry)), -1, "missing tag filters out")

  local other = { ordinal = "b.md", tags = { "work" } }
  T.eq((filter("#music", other)), -1, "unrelated tag filters out")
end)

T.test("pick_links builds a picker from the current buffer's links", function()
  local captured = {}
  stub_telescope(captured)

  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "see [[Alpha]] and [[Beta|Shown]]" })
  vim.api.nvim_set_current_buf(buf)

  require("note-manager").pick_links({ root = dir })

  T.truthy(captured.table, "finder table created")
  T.eq(#captured.table.results, 2)

  local entry = captured.table.entry_maker(captured.table.results[2])
  T.eq(entry.link.file, "Beta")
  T.eq(entry.lnum, 1)
  T.eq(entry.display, "   1  Shown")
  T.truthy(captured.found, "picker.find() called")

  vim.api.nvim_buf_delete(buf, { force = true })
  vim.fn.delete(dir, "rf")
end)

T.test("pick_links previews the resolved target file", function()
  local captured = {}
  stub_telescope(captured)

  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "[[Alpha#Intro]]" }, dir .. "/Index.md")
  vim.fn.writefile({ "# Alpha", "## Intro", "body" }, dir .. "/Alpha.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Index.md"))

  require("note-manager").pick_links({ root = dir })

  local entry = captured.table.entry_maker(captured.table.results[1])
  T.eq(entry.path, dir .. "/Alpha.md", "previews the linked file")
  T.eq(entry.lnum, 2, "positioned at the heading")
  T.eq(entry.display, "   1  Alpha#Intro")

  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end)

T.test("link aliases are searchable in the finder", function()
  local captured = {}
  stub_telescope(captured)
  require("note-manager.telescope").find_files("/vault", {
    {
      text = "note.md",
      display = "note.md",
      data = {
        path = "/vault/note.md",
        rel = "note.md",
        aliases = { "Front" },
        link_aliases = { "Back Alias" },
      },
    },
  }, {})

  local entry = captured.table.entry_maker(captured.table.results[1])
  T.truthy(entry.ordinal:find("Front", 1, true), "frontmatter alias searchable")
  T.truthy(entry.ordinal:find("Back Alias", 1, true), "link alias searchable")
end)

T.test("find_files honours a root option", function()
  local captured = {}
  stub_telescope(captured)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "# A" }, dir .. "/A.md")

  require("note-manager").find_files({ root = dir })

  local rels = {}
  for _, r in ipairs(captured.table.results) do
    rels[#rels + 1] = r.rel
  end
  T.eq(rels, { "A.md" })
  vim.fn.delete(dir, "rf")
end)

T.test(":NoteFind <dir> searches that directory", function()
  local captured = {}
  stub_telescope(captured)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "# A" }, dir .. "/A.md")

  require("note-manager")
  vim.cmd("NoteFind " .. vim.fn.fnameescape(dir))

  local rels = {}
  for _, r in ipairs(captured.table.results) do
    rels[#rels + 1] = r.rel
  end
  T.eq(rels, { "A.md" })
  vim.fn.delete(dir, "rf")
end)

T.test("backlinks builds a picker from the vault", function()
  local captured = {}
  stub_telescope(captured)

  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "# B" }, dir .. "/B.md")
  vim.fn.writefile({ "see [[B]] here" }, dir .. "/A.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/B.md"))

  require("note-manager").backlinks({ root = dir })

  T.truthy(captured.table, "finder table created")
  T.eq(#captured.table.results, 1)
  local entry = captured.table.entry_maker(captured.table.results[1])
  T.eq(entry.path, dir .. "/A.md")
  T.eq(entry.lnum, 1)
  T.truthy(entry.display:find("A.md:1", 1, true), "shows source:line")
  T.truthy(entry.display:find("[link]", 1, true), "shows kind")
  T.truthy(captured.found, "picker.find() called")

  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end)

T.test("recent picker lists frecency-ranked notes", function()
  local captured = {}
  stub_telescope(captured)

  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local history = require("note-manager.history")
  history.clear(dir)
  history.record(dir, "A.md", "view", 1000)
  history.record(dir, "B.md", "edit", 1001)

  require("note-manager.recent").pick({ root = dir })

  T.truthy(captured.table, "finder table created")
  local rels = {}
  for _, r in ipairs(captured.table.results) do
    rels[#rels + 1] = r.rel
  end
  T.eq(rels, { "B.md", "A.md" }, "edits rank above views")

  local entry = captured.table.entry_maker(captured.table.results[1])
  T.truthy(entry.display:find("B.md", 1, true), "shows the path")
  T.truthy(captured.found, "picker.find() called")

  vim.fn.delete(dir, "rf")
end)

T.test("find_files hides Archive/ and relic notes", function()
  local captured = {}
  stub_telescope(captured)
  require("note-manager.telescope").find_files("/vault", {
    { text = "keep.md", display = "keep.md", data = { path = "/vault/keep.md", rel = "keep.md", tags = {} } },
    { text = "old.md", display = "old.md", data = { path = "/vault/old.md", rel = "old.md", tags = { "relic" } } },
    { text = "arch.md", display = "arch.md", data = { path = "/vault/Archive/arch.md", rel = "Archive/arch.md", tags = {} } },
  }, {})

  local rels = {}
  for _, r in ipairs(captured.table.results) do
    rels[#rels + 1] = r.rel
  end
  T.eq(rels, { "keep.md" }, "relic and Archive/ are hidden")
end)

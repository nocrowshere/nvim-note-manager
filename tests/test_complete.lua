local T = _G.NMTEST
local complete = require("note-manager.complete")

local function cleanup(dir)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

T.test("detects name and heading completion contexts", function()
  local buf = vim.api.nvim_create_buf(false, true)

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "see [[No" })
  local ctx = complete.context(buf, 1, 8)
  T.eq(ctx.kind, "name")
  T.eq(ctx.start, 6)
  T.eq(ctx.base, "No")

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "see [[Note#In" })
  ctx = complete.context(buf, 1, 13)
  T.eq(ctx.kind, "heading")
  T.eq(ctx.target, "Note")
  T.eq(ctx.base, "In")
  T.eq(ctx.start, 11)

  -- display part / closed link / plain text produce no context
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "[[Note|Dis" })
  T.falsy(complete.context(buf, 1, 10))
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "[[Note]] here" })
  T.falsy(complete.context(buf, 1, 10))
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "hello world" })
  T.falsy(complete.context(buf, 1, 5))

  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("detects tag contexts in the frontmatter", function()
  local buf = vim.api.nvim_create_buf(false, true)
  local function set(lines)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  end

  set({ "---", "tags:", "  - mus", "---" })
  local c = complete.tag_context(buf, 3, 7)
  T.eq(c.kind, "tag")
  T.eq(c.start, 4)
  T.eq(c.base, "mus")
  T.eq(complete.context(buf, 3, 7).kind, "tag", "context falls back to tags")

  set({ "---", "tags: mus", "---" })
  c = complete.tag_context(buf, 2, 9)
  T.eq(c.kind, "tag")
  T.eq(c.start, 6)
  T.eq(c.base, "mus")

  set({ "---", "tags: [mus, ot", "---" })
  c = complete.tag_context(buf, 2, 14)
  T.eq(c.kind, "tag")
  T.eq(c.base, "ot")

  -- key that is not a tag key, and text outside the frontmatter
  set({ "---", "title: mus", "---" })
  T.falsy(complete.tag_context(buf, 2, 10))
  set({ "# mus" })
  T.falsy(complete.tag_context(buf, 1, 5))

  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("completes tags collected from the vault", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile(
    { "---", "tags:", "  - music", "  - music/analysis", "---", "# A" },
    dir .. "/A.md"
  )
  vim.fn.writefile({ "---", "tags: [music, physics]", "---", "# B" }, dir .. "/B.md")
  complete.invalidate()

  local words, menus = {}, {}
  for _, item in ipairs(complete.entries(dir, { kind = "tag", base = "" })) do
    words[#words + 1] = item.word
    menus[#menus + 1] = item.menu
  end
  T.truthy(vim.tbl_contains(words, "music"))
  T.truthy(vim.tbl_contains(words, "music/analysis"))
  T.truthy(vim.tbl_contains(words, "physics"))
  T.eq(#words, 3, "tags are de-duplicated")
  T.eq(menus[1], "tag")

  cleanup(dir)
end)

T.test("builds name, alias and path entries", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "# Alpha" }, dir .. "/Alpha.md")
  vim.fn.writefile({ "---", "aliases:", "  - Bee", "---", "# Beta" }, dir .. "/Beta.md")
  vim.fn.mkdir(dir .. "/sub", "p")
  vim.fn.writefile({ "# Alpha" }, dir .. "/sub/Alpha.md")
  complete.invalidate()

  local words = {}
  for _, item in ipairs(complete.entries(dir, { kind = "name", base = "" })) do
    words[#words + 1] = item.word
  end
  T.truthy(vim.tbl_contains(words, "Alpha"))
  T.truthy(vim.tbl_contains(words, "Beta"))
  T.truthy(vim.tbl_contains(words, "Bee"), "alias offered")
  T.truthy(vim.tbl_contains(words, "sub/Alpha"), "path variant for ambiguous basename")

  cleanup(dir)
end)

T.test("completes headings of the target note", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "# Alpha", "text", "## Intro", "### Deep" }, dir .. "/Alpha.md")
  complete.invalidate()

  local words = {}
  for _, item in ipairs(complete.entries(dir, { kind = "heading", target = "Alpha", base = "" })) do
    words[#words + 1] = item.word
  end
  T.truthy(vim.tbl_contains(words, "Alpha"))
  T.truthy(vim.tbl_contains(words, "Intro"))
  T.truthy(vim.tbl_contains(words, "Deep"))

  cleanup(dir)
end)

T.test("filters candidates by prefix, case-insensitively", function()
  local items = { { word = "Alpha" }, { word = "Beta" }, { word = "alphabet" } }
  T.eq(#complete.filter(items, "al"), 2)
  T.eq(#complete.filter(items, ""), 3)
end)

T.test("defers to cmp only when note_manager is an active source", function()
  package.loaded["cmp"] = nil
  T.falsy(complete._cmp_uses_note_manager(), "no cmp -> use built-in")

  package.loaded["cmp"] = {
    core = {
      get_sources = function()
        return { { name = "buffer" }, { name = "note_manager" } }
      end,
    },
  }
  T.truthy(complete._cmp_uses_note_manager(), "note_manager active -> defer")

  package.loaded["cmp"] = {
    core = {
      get_sources = function()
        return { { name = "buffer" }, { name = "path" } }
      end,
    },
  }
  T.falsy(complete._cmp_uses_note_manager(), "note_manager absent -> use built-in")

  package.loaded["cmp"] = nil
end)

T.test("hides Archive/ and relic notes from completion", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "# Keep" }, dir .. "/Keep.md")
  vim.fn.writefile({ "---", "tags:", "  - relic", "---", "# Old" }, dir .. "/Old.md")
  vim.fn.mkdir(dir .. "/Archive", "p")
  vim.fn.writefile({ "# Arch" }, dir .. "/Archive/Arch.md")
  complete.invalidate()

  local words = {}
  for _, item in ipairs(complete.entries(dir, { kind = "name", base = "" })) do
    words[#words + 1] = item.word
  end
  T.truthy(vim.tbl_contains(words, "Keep"))
  T.falsy(vim.tbl_contains(words, "Old"), "relic hidden")
  T.falsy(vim.tbl_contains(words, "Arch"), "Archive/ hidden")

  cleanup(dir)
end)

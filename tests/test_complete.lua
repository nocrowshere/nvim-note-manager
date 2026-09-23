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

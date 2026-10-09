local T = _G.NMTEST
local fm = require("note-manager.frontmatter")

local function buf_with(lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  return buf
end

local function lines(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

T.test("gets and sets frontmatter keys", function()
  local buf = buf_with({ "---", "tags: [music]", "---", "# A" })
  T.eq(fm.get(buf, "due"), nil)

  fm.set(buf, "due", "2026-10-15")
  T.eq(fm.get(buf, "due"), "2026-10-15")

  fm.set(buf, "due", "2026-11-01")
  T.eq(fm.get(buf, "due"), "2026-11-01")
  T.eq(lines(buf), { "---", "tags: [music]", "due: 2026-11-01", "---", "# A" })

  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("creates frontmatter when missing", function()
  local buf = buf_with({ "# A" })
  fm.set(buf, "due", "2026-10-15")
  T.eq(lines(buf), { "---", "due: 2026-10-15", "---", "", "# A" })
  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("adds a tag to inline and block lists", function()
  local b1 = buf_with({ "---", "tags: [music]", "---" })
  fm.add_tag(b1, "complete")
  T.eq(fm.get(b1, "tags"), "[music, complete]")
  fm.add_tag(b1, "complete")
  T.eq(fm.get(b1, "tags"), "[music, complete]", "no duplicate")
  vim.api.nvim_buf_delete(b1, { force = true })

  local b2 = buf_with({ "---", "tags:", "  - music", "---" })
  fm.add_tag(b2, "complete")
  T.eq(lines(b2), { "---", "tags:", "  - music", "  - complete", "---" })
  vim.api.nvim_buf_delete(b2, { force = true })

  local b3 = buf_with({ "# A" })
  fm.add_tag(b3, "complete")
  T.eq(lines(b3), { "---", "tags: [complete]", "---", "", "# A" })
  vim.api.nvim_buf_delete(b3, { force = true })
end)

T.test("removes and renames tags", function()
  local b = buf_with({ "---", "tags: [reference, reference/unextracted, music]", "---" })
  fm.remove_tag(b, "reference/unextracted")
  T.eq(fm.get(b, "tags"), "[reference, music]")
  fm.rename_tag(b, "reference", "source")
  T.eq(fm.get(b, "tags"), "[music, source]")
  vim.api.nvim_buf_delete(b, { force = true })

  local blk = buf_with({ "---", "tags:", "  - reference", "  - reference/unextracted", "---" })
  fm.remove_tag(blk, "reference/unextracted")
  T.eq(lines(blk), { "---", "tags:", "  - reference", "---" })
  vim.api.nvim_buf_delete(blk, { force = true })
end)

local T = _G.NMTEST
local extract = require("note-manager.extract")
local unfold = require("note-manager.unfold")

local function tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

local function write(dir, rel, lines)
  local path = dir .. "/" .. rel
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

local function write_template(dir)
  write(dir, "Templates/Base.md", {
    "---",
    'id: "{{title}}"',
    'date_created: "{{date}}"',
    "---",
    "",
    "# {{title}}",
    "",
    "{{content}}",
    "",
    "## See also",
  })
end

local function edit(dir, rel)
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/" .. rel))
  return vim.api.nvim_get_current_buf()
end

local function cleanup(dir)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

T.test("extract then unfold restores the section and deletes the note", function()
  local dir = tmpdir()
  write_template(dir)
  write(dir, "Parent.md", {
    "# Parent",
    "## Harmony",
    "some harmony body",
    "### Detail",
    "detail body",
    "## Other",
    "other body",
  })

  edit(dir, "Parent.md")
  local pbuf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  T.truthy(extract.header())
  T.eq(vim.fn.filereadable(dir .. "/Parent - Harmony.md"), 1, "note extracted")

  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  T.truthy(unfold.unfold({ root = dir }))

  T.eq(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), {
    "# Parent",
    "## Harmony",
    "",
    "some harmony body",
    "### Detail",
    "detail body",
    "## Other",
    "other body",
  }, "section unfolded without template boilerplate")
  T.eq(vim.fn.filereadable(dir .. "/Parent - Harmony.md"), 0, "source note removed")
  T.eq(vim.api.nvim_get_current_buf(), pbuf, "stays in the original buffer")

  cleanup(dir)
end)

T.test("unfolds a non-template note's whole body", function()
  local dir = tmpdir()
  write_template(dir)
  write(dir, "Plain.md", { "---", "title: x", "---", "just text", "## sub", "more" })
  write(dir, "Host.md", { "# Host", "## [[Plain]]" })

  edit(dir, "Host.md")
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  T.truthy(unfold.unfold({ root = dir }))

  T.eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), {
    "# Host",
    "## Plain",
    "",
    "just text",
    "### sub",
    "more",
  }, "whole body minus frontmatter, re-levelled")
  T.eq(vim.fn.filereadable(dir .. "/Plain.md"), 0, "source note removed")

  cleanup(dir)
end)

T.test("re-levels content under a deeper heading", function()
  local dir = tmpdir()
  write_template(dir)
  write(dir, "Plain.md", { "just text", "## sub", "more" })
  write(dir, "Host.md", { "### [[Plain]]" })

  edit(dir, "Host.md")
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  T.truthy(unfold.unfold({ root = dir }))

  T.eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), {
    "### Plain",
    "",
    "just text",
    "#### sub",
    "more",
  })

  cleanup(dir)
end)

T.test("unfolds an inline link at enclosing level + 1", function()
  local dir = tmpdir()
  write_template(dir)
  write(dir, "Plain.md", { "just text", "## sub", "more" })
  write(dir, "Host.md", { "# Host", "## Section", "See [[Plain]] here." })

  edit(dir, "Host.md")
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 3, 0 })
  T.truthy(unfold.unfold({ root = dir }))

  T.eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), {
    "# Host",
    "## Section",
    "See Plain here.",
    "",
    "just text",
    "#### sub",
    "more",
  })

  cleanup(dir)
end)

T.test("does nothing when the link target is missing", function()
  local dir = tmpdir()
  write(dir, "Host.md", { "# Host", "## [[Missing]]" })

  edit(dir, "Host.md")
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })

  T.falsy(unfold.unfold({ root = dir }))
  T.eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "# Host", "## [[Missing]]" })

  cleanup(dir)
end)

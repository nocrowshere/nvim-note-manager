local T = _G.NMTEST
local extract = require("note-manager.extract")
local template = require("note-manager.template")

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

local function cleanup(dir)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

T.test("{{content}} is inserted, empty content removes the marker", function()
  local with = template.render("# T\n\n{{content}}\n\n## X", { title = "T", content = "body" })
  T.eq(with, "# T\n\nbody\n\n## X")
  local without = template.render("# T\n\n{{content}}\n\n## X", { title = "T" })
  T.eq(without, "# T\n\n## X")
end)

T.test("extracts a heading section into <stem> - <heading>.md", function()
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

  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Parent.md"))
  local pbuf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })

  T.truthy(extract.header(), "extracted")

  local newpath = dir .. "/Parent - Harmony.md"
  T.eq(vim.fn.filereadable(newpath), 1, "new note created")
  local content = table.concat(vim.fn.readfile(newpath), "\n")
  T.truthy(content:find('id: "Parent - Harmony"', 1, true), "title in frontmatter")
  T.truthy(content:find("some harmony body", 1, true), "body moved")
  T.truthy(content:find("\n## Detail\n", 1, true), "nested heading re-levelled to fit the new note")
  T.falsy(content:find("### Detail", 1, true), "old heading level not kept")
  T.truthy(content:find("detail body", 1, true), "nested body kept")
  T.falsy(content:find("other body", 1, true), "sibling section excluded")

  local plines = vim.api.nvim_buf_get_lines(pbuf, 0, -1, false)
  T.eq(plines, {
    "# Parent",
    "## [[Parent - Harmony|Harmony]]",
    "## Other",
    "other body",
  }, "heading replaced with a link and the section body removed")
  T.eq(vim.api.nvim_get_current_buf(), pbuf, "stays in the original buffer")

  cleanup(dir)
end)

T.test("extracting a level-1 heading leaves body levels unchanged", function()
  local dir = tmpdir()
  write_template(dir)
  write(dir, "Doc.md", {
    "# Doc",
    "## A",
    "### B",
    "body",
  })

  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Doc.md"))
  local pbuf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })

  T.truthy(extract.header(), "extracted")

  local content = table.concat(vim.fn.readfile(dir .. "/Doc - Doc.md"), "\n")
  T.truthy(content:find("\n## A\n", 1, true), "level 2 kept")
  T.truthy(content:find("\n### B\n", 1, true), "level 3 kept")

  T.eq(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), {
    "# [[Doc - Doc|Doc]]",
  }, "whole note body removed")
  T.eq(vim.api.nvim_get_current_buf(), pbuf, "stays in the original buffer")

  cleanup(dir)
end)

T.test("extracting a deep heading re-levels its children under the new title", function()
  local dir = tmpdir()
  write_template(dir)
  write(dir, "Doc.md", {
    "# Doc",
    "## A",
    "### Detail",
    "#### Deep",
    "deep body",
    "## B",
    "b body",
  })

  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Doc.md"))
  vim.api.nvim_win_set_cursor(0, { 3, 0 })

  T.truthy(extract.header(), "extracted")

  local content = table.concat(vim.fn.readfile(dir .. "/Doc - Detail.md"), "\n")
  T.truthy(content:find("\n## Deep\n", 1, true), "level 4 becomes level 2")
  T.falsy(content:find("#### Deep", 1, true), "old deep level not kept")
  T.falsy(content:find("b body", 1, true), "sibling section excluded")

  cleanup(dir)
end)

T.test("extracts a visual selection with a prompted name", function()
  local dir = tmpdir()
  write_template(dir)
  write(dir, "Doc.md", { "hello world" })

  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Doc.md"))
  local buf = vim.api.nvim_get_current_buf()

  extract.selection("New Note", { text = "hello", l1 = 0, c1 = 0, l2 = 0, c2 = 5 })

  local newpath = dir .. "/New Note.md"
  T.eq(vim.fn.filereadable(newpath), 1, "new note created")
  T.truthy(table.concat(vim.fn.readfile(newpath), "\n"):find("hello", 1, true), "selection moved")

  T.eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], "[[New Note]] world", "selection replaced")
  T.eq(vim.api.nvim_get_current_buf(), buf, "stays in the original buffer")

  cleanup(dir)
end)

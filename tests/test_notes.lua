local T = _G.NMTEST
local template = require("note-manager.template")
local notes = require("note-manager.notes")

-- A copy of the vault's Templater base template.
local BASE = [==[<%*
let title = tp.file.title
if (title.startsWith("Untitled")) {
title = await tp.system.prompt("Title");
await tp.file.rename(`${title}`);
} 
tR += "---"
%>

id: "<%* tR += `${title}` %>"
date_created: "<%tp.file.creation_date("DD:MM:YYYY")%>"
aliases:
- "<%* tR += `${title}` %>"
tags:
---

# <%* tR += `${title}` %>

{{content}}

## See also

## Reference
]==]

local function tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

local function cleanup(dir)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

local function write_template(dir)
  vim.fn.mkdir(dir .. "/Templates", "p")
  vim.fn.writefile(vim.split(BASE:gsub("\n$", ""), "\n", { plain = true }), dir .. "/Templates/Base.md")
end

T.test("formats dates", function()
  local ts = os.time({ year = 2026, month = 9, day = 24, hour = 10, min = 5, sec = 7 })
  T.eq(template.date("DD:MM:YYYY", ts), "24:09:2026")
  T.eq(template.date("YYYY-MM-DD", ts), "2026-09-24")
  T.eq(template.date("HH:mm:ss", ts), "10:05:07")
end)

T.test("renders core-style placeholders", function()
  local ts = os.time({ year = 2026, month = 9, day = 24 })
  local out = template.render("# {{title}}\n\ncreated {{date}}\n", {
    title = "X",
    date_format = "YYYY-MM-DD",
    time = ts,
  })
  T.eq(out, "# X\n\ncreated 2026-09-24\n")
end)

T.test("renders the base Templater template", function()
  local ts = os.time({ year = 2026, month = 9, day = 24, hour = 10, min = 0, sec = 0 })
  local out = template.render(BASE, { title = "My Note", date_format = "DD:MM:YYYY", time = ts })
  local expected = '---\n\nid: "My Note"\ndate_created: "24:09:2026"\naliases:\n- "My Note"\ntags:\n---\n\n# My Note\n\n## See also\n\n## Reference\n'
  T.eq(out, expected)
end)

T.test("creates a note from the template", function()
  local dir = tmpdir()
  write_template(dir)
  vim.fn.writefile({ "# Home" }, dir .. "/Home.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Home.md"))

  local path = notes.create({ name = "My Note", root = dir, open = false })
  T.eq(path, dir .. "/My Note.md", "created in the current folder")

  local content = table.concat(vim.fn.readfile(path), "\n")
  T.truthy(content:find('id: "My Note"', 1, true), "title in frontmatter")
  T.truthy(content:find("# My Note", 1, true), "title heading")
  T.truthy(content:match('date_created: "%d%d:%d%d:%d%d%d%d"'), "creation date")

  T.falsy(notes.create({ name = "My Note", root = dir, open = false }), "refuses an existing note")

  cleanup(dir)
end)

T.test("creates subfolders for a path-style name", function()
  local dir = tmpdir()
  write_template(dir)
  vim.fn.writefile({ "# Home" }, dir .. "/Home.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Home.md"))

  local path = notes.create({ name = "sub/Note", root = dir, open = false })
  T.eq(path, dir .. "/sub/Note.md")

  cleanup(dir)
end)

T.test("following a missing link creates the note", function()
  local dir = tmpdir()
  write_template(dir)
  vim.fn.writefile({ "see [[New Note]]" }, dir .. "/Index.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Index.md"))

  require("note-manager.links").follow({ root = dir })

  local path = dir .. "/New Note.md"
  T.eq(vim.fn.filereadable(path), 1, "note created")
  T.truthy(table.concat(vim.fn.readfile(path), "\n"):find("# New Note", 1, true), "from template")

  cleanup(dir)
end)

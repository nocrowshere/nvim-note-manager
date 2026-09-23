local T = _G.NMTEST
local links = require("note-manager.links")
local index = require("note-manager.index")

local function cleanup_dir(dir)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

T.test("extracts wikilinks with display text", function()
  local ls = links.links_in_line("see [[Note]] and [[Other|Display]] here")
  T.eq(#ls, 2)
  T.eq(ls[1].file, "Note")
  T.eq(ls[1].display, nil)
  T.eq(ls[2].file, "Other")
  T.eq(ls[2].display, "Display")
end)

T.test("parses headings, blocks, paths and embeds", function()
  local l = links.links_in_line("![[folder/Note#My Heading|Shown]]")[1]
  T.eq(l.file, "folder/Note")
  T.eq(l.heading, "My Heading")
  T.eq(l.display, "Shown")
  T.truthy(l.is_embed)

  local b = links.links_in_line("[[Note#^abc123]]")[1]
  T.eq(b.file, "Note")
  T.eq(b.block, "abc123")
  T.eq(b.heading, nil)

  local same = links.links_in_line("[[#Heading]]")[1]
  T.eq(same.file, "")
  T.eq(same.heading, "Heading")

  T.eq(links.links_in_line("[[Note.md]]")[1].file, "Note.md")
end)

T.test("reports byte offsets for the target", function()
  -- indices: x=1 sp=2 [=3 [=4 N=5 ... |=9 D=10 ]=11 ]=12
  local l = links.links_in_line("x [[Note|D]] y")[1]
  T.eq(l.start_col, 2)
  T.eq(l.end_col, 12)
  T.eq(l.content_start, 4)
  T.eq(l.file_raw, "Note")
end)

T.test("resolves by path, same dir, basename and alias", function()
  local items = {
    { data = { path = "/v/a/Note.md", rel = "a/Note.md", aliases = { "First" } } },
    { data = { path = "/v/b/Note.md", rel = "b/Note.md", aliases = {} } },
    { data = { path = "/v/Other.md", rel = "Other.md", aliases = { "Second" } } },
  }
  local idx = index.build(items)

  T.eq(index.resolve(idx, "a/Note", nil), { "/v/a/Note.md" })
  T.eq(index.resolve(idx, "a/Note.md", nil), { "/v/a/Note.md" })
  T.eq(index.resolve(idx, "Note", nil), { "/v/a/Note.md", "/v/b/Note.md" })
  T.eq(index.resolve(idx, "Note", "b"), { "/v/b/Note.md", "/v/a/Note.md" })
  T.eq(index.resolve(idx, "First", nil), { "/v/a/Note.md" })
  T.eq(index.resolve(idx, "Second", nil), { "/v/Other.md" })
  T.eq(index.resolve(idx, "a/note", nil), { "/v/a/Note.md" })
  T.eq(index.resolve(idx, "Nope", nil), {})
end)

T.test("disambiguates a link target, keeping display and heading", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "See [[Note#Intro|the note]] here" })
  local link = links.links_in_line(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1])[1]
  link.lnum = 1
  links.disambiguate(buf, link, "/v/b/Note.md", "/v")
  T.eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], "See [[b/Note#Intro|the note]] here")
  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("finds headings (including nested)", function()
  local lines = { "# Top", "text", "## Sub", "## Other", "### Deep" }
  T.eq(links.find_heading(lines, "Top"), 1)
  T.eq(links.find_heading(lines, "Sub"), 3)
  T.eq(links.find_heading(lines, "Top#Sub"), 3)
  T.eq(links.find_heading(lines, "Other##Deep"), 5)
  T.falsy(links.find_heading(lines, "Nope"))
end)

T.test("follows a link to another note", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "# Beta", "", "see [[Alpha]]" }, dir .. "/Beta.md")
  vim.fn.writefile({ "# Alpha", "## Intro", "body" }, dir .. "/Alpha.md")

  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Beta.md"))
  vim.api.nvim_win_set_cursor(0, { 3, 6 })
  links.follow({ root = dir })

  T.eq(vim.api.nvim_buf_get_name(0), dir .. "/Alpha.md")
  cleanup_dir(dir)
end)

T.test("following [[Alpha#Intro]] opens the note at the heading", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "# Beta", "see [[Alpha#Intro]]" }, dir .. "/Beta.md")
  vim.fn.writefile({ "# Alpha", "text", "## Intro", "body" }, dir .. "/Alpha.md")

  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Beta.md"))
  vim.api.nvim_win_set_cursor(0, { 2, 6 })
  links.follow({ root = dir })

  T.eq(vim.api.nvim_buf_get_name(0), dir .. "/Alpha.md")
  T.eq(vim.api.nvim_win_get_cursor(0)[1], 3)
  cleanup_dir(dir)
end)

T.test("computes visible geometry for link forms", function()
  local function g(line)
    return links.visible_geometry(links.links_in_line(line)[1])
  end

  local display = g("[[Target|Form]]")
  T.eq(display.conceal_start, 0)
  T.eq(display.visible_start, 9)
  T.eq(display.visible_end, 13)
  T.eq(display.end_col, 15)
  T.eq(display.text, "Form")

  local plain = g("[[Target]]")
  T.eq(plain.visible_start, 2)
  T.eq(plain.visible_end, 8)
  T.eq(plain.end_col, 10)
  T.eq(plain.text, "Target")

  local embed = g("![[Note]]")
  T.eq(embed.conceal_start, 0)
  T.eq(embed.visible_start, 3)
  T.eq(embed.visible_end, 7)
  T.eq(embed.text, "Note")

  T.eq(g("[[Note#Heading]]").text, "Note#Heading")
  T.eq(g("[[#Heading]]").text, "#Heading")
end)

T.test("annotates wikilinks with conceal + highlight extmarks", function()
  local render = require("note-manager.render")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "## [[Target|Form]]" })
  render.annotate(buf)

  local marks = vim.api.nvim_buf_get_extmarks(buf, render.namespace(), 0, -1, { details = true })
  local by = {}
  for _, m in ipairs(marks) do
    by[m[3]] = m[4] or {}
  end

  T.truthy(by[3] and by[3].end_col == 12, "prefix [[Target| concealed")
  T.truthy(by[16] and by[16].end_col == 18, "suffix ]] concealed")
  T.truthy(by[12] and by[12].end_col == 16, "display highlighted")
  T.eq(by[12].hl_group, "NoteManagerLink")

  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("does not render links inside fenced code", function()
  local render = require("note-manager.render")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "```", "[[Target|Form]]", "```" })
  render.annotate(buf)
  T.eq(vim.api.nvim_buf_get_extmarks(buf, render.namespace(), 0, -1, {}), {})
  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("underlines markdown links and bare URLs", function()
  local render = require("note-manager.render")
  local buf = vim.api.nvim_create_buf(false, true)
  local line = "see [Form](https://example.com) and https://ex.org/x."
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { line })
  render.annotate(buf)

  local marks = vim.api.nvim_buf_get_extmarks(buf, render.namespace(), 0, -1, { details = true })
  local texts = {}
  for _, m in ipairs(marks) do
    if m[4] and m[4].hl_group == "NoteManagerLink" then
      texts[#texts + 1] = line:sub(m[3] + 1, m[4].end_col)
    end
  end

  T.truthy(vim.tbl_contains(texts, "Form"), "markdown link label underlined")
  T.truthy(vim.tbl_contains(texts, "https://ex.org/x"), "bare URL underlined")
  T.falsy(vim.tbl_contains(texts, "https://example.com"), "url inside () not separately underlined")

  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("does not render links inside inline code", function()
  local render = require("note-manager.render")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "and `[code](https://nope)` here" })
  render.annotate(buf)

  local count = 0
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, render.namespace(), 0, -1, { details = true })) do
    if m[4] and m[4].hl_group then
      count = count + 1
    end
  end
  T.eq(count, 0, "nothing rendered inside inline code")
  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("underlines image alt text and autolinks", function()
  local render = require("note-manager.render")
  local buf = vim.api.nvim_create_buf(false, true)
  local line = "![Alt](https://img.example) and <https://auto.example>"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { line })
  render.annotate(buf)

  local texts = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, render.namespace(), 0, -1, { details = true })) do
    if m[4] and m[4].hl_group then
      texts[#texts + 1] = line:sub(m[3] + 1, m[4].end_col)
    end
  end
  T.truthy(vim.tbl_contains(texts, "Alt"), "image alt underlined")
  T.truthy(vim.tbl_contains(texts, "https://auto.example"), "autolink underlined without brackets")
  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("does not treat wikilinks as standard markdown links", function()
  local render = require("note-manager.render")
  local buf = vim.api.nvim_create_buf(false, true)
  local line = "see [[Target|Form]]"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { line })
  render.annotate(buf)

  local texts = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, render.namespace(), 0, -1, { details = true })) do
    if m[4] and m[4].hl_group then
      texts[#texts + 1] = line:sub(m[3] + 1, m[4].end_col)
    end
  end
  T.truthy(vim.tbl_contains(texts, "Form"), "wikilink display highlighted")
  T.falsy(vim.tbl_contains(texts, "Target|Form"), "not highlighted as a standard link")
  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("regex fallback renders links and skips fenced code", function()
  local render = require("note-manager.render")
  local buf = vim.api.nvim_create_buf(false, true)
  local lines = { "see [Form](https://example.com)", "```", "[X](https://y)", "```" }
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_clear_namespace(buf, render.namespace(), 0, -1)
  render.annotate_regex(buf, lines)

  local rows = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, render.namespace(), 0, -1, { details = true })) do
    if m[4] and m[4].hl_group then
      rows[#rows + 1] = m[2]
    end
  end
  T.truthy(vim.tbl_contains(rows, 0), "link outside code rendered")
  T.falsy(vim.tbl_contains(rows, 2), "no render inside fenced code")
  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("lists links in a buffer with line numbers", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    "first [[Alpha]] here",
    "then [[Beta|Shown]] and [[Gamma#Intro]]",
  })
  local list = links.links_in_buffer(buf)
  T.eq(#list, 3)
  T.eq(list[1].file, "Alpha")
  T.eq(list[1].lnum, 1)
  T.eq(list[2].file, "Beta")
  T.eq(list[2].lnum, 2)
  T.eq(links.link_text(list[2]), "Shown")
  T.eq(links.link_text(list[3]), "Gamma#Intro")
  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("collects code ranges from a string", function()
  local ts = require("note-manager.ts")
  local content = "see [Form](https://x) and `[code](https://y)` here\n\n```\n[[B]]\n```\n"
  local data = ts.collect_string(content)
  T.truthy(data, "collected")
  local inline, fence = false, false
  for _, r in ipairs(data.code) do
    if r.sr == 0 then
      inline = true
    end
    if r.sr == 2 then
      fence = true
    end
  end
  T.truthy(inline, "inline code range found")
  T.truthy(fence, "fenced code range found")
end)

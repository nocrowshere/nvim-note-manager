local T = _G.NMTEST
local metadata = require("note-manager.metadata")

local function aliases(content)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local path = dir .. "/note.md"
  vim.fn.writefile(vim.split(content, "\n"), path)
  local res = metadata.read(path).aliases
  vim.fn.delete(dir, "rf")
  return res
end

local function tags_of(content)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local path = dir .. "/note.md"
  vim.fn.writefile(vim.split(content, "\n"), path)
  local res = metadata.read(path).tags
  vim.fn.delete(dir, "rf")
  return res
end

T.test("parses a block alias list", function()
  T.eq(aliases("---\naliases:\n  - Foo\n  - Bar\n---\n# body\n"), { "Foo", "Bar" })
end)

T.test("parses an inline alias list", function()
  T.eq(aliases("---\naliases: [Foo, Bar Baz]\n---\n"), { "Foo", "Bar Baz" })
end)

T.test("parses a scalar alias", function()
  T.eq(aliases("---\naliases: Foo\n---\n"), { "Foo" })
end)

T.test("supports the singular 'alias' key and quotes", function()
  T.eq(aliases("---\nalias: \"Foo Bar\"\n---\n"), { "Foo Bar" })
  T.eq(aliases("---\nalias: 'Baz'\n---\n"), { "Baz" })
end)

T.test("strips trailing comments from aliases", function()
  T.eq(aliases("---\naliases:\n  - Foo # primary\n  - Bar\n---\n"), { "Foo", "Bar" })
end)

T.test("deduplicates aliases", function()
  T.eq(aliases("---\naliases: [Foo, Foo, Bar]\n---\n"), { "Foo", "Bar" })
end)

T.test("returns nothing when there is no frontmatter", function()
  T.eq(aliases("# Title\naliases: [Foo]\n"), {})
end)

T.test("returns nothing when frontmatter has no aliases", function()
  T.eq(aliases("---\ntitle: Hello\ntags: [x]\n---\n"), {})
end)

T.test("returns nothing when frontmatter is unterminated", function()
  T.eq(aliases("---\naliases: [Foo]\nno closing delimiter\n"), {})
end)

T.test("handles an empty inline alias list", function()
  T.eq(aliases("---\naliases: []\n---\n"), {})
end)

T.test("handles a missing file gracefully", function()
  local res = metadata.read(vim.fn.tempname() .. "/does-not-exist.md")
  T.eq(res.aliases, {})
end)

T.test("parses frontmatter tags (block, inline, scalar)", function()
  T.eq(tags_of("---\ntags:\n  - music/analysis\n  - todo\n---\n"), { "music/analysis", "todo" })
  T.eq(tags_of("---\ntags: [music, todo]\n---\n"), { "music", "todo" })
  T.eq(tags_of("---\ntags: music\n---\n"), { "music" })
  T.eq(tags_of("---\ntag: solo\n---\n"), { "solo" })
end)

T.test("returns empty tags without frontmatter", function()
  T.eq(tags_of("# body\ntags: [music]\n"), {})
end)

T.test("parses unindented tag lists", function()
  T.eq(tags_of("---\ntags:\n- music\n- todo\n---\n"), { "music", "todo" })
end)

T.test("matches frontmatter keys case-insensitively", function()
  T.eq(tags_of("---\nTags:\n  - music\n---\n"), { "music" })
  T.eq(aliases("---\nAliases: [Foo]\n---\n"), { "Foo" })
end)

T.test("splits comma scalars for tags (but not aliases)", function()
  T.eq(tags_of("---\ntags: music, todo\n---\n"), { "music", "todo" })
  T.eq(aliases("---\naliases: Foo, Bar\n---\n"), { "Foo, Bar" })
end)

T.test("parses scalar and list properties", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local path = dir .. "/note.md"
  vim.fn.writefile({
    "---",
    "due: 2026-01-01",
    "interval: 3",
    "context: [home, desk]",
    "tags: [music]",
    "---",
    "# body",
  }, path)
  local props = metadata.read(path).properties
  T.eq(props.due, "2026-01-01")
  T.eq(props.interval, "3")
  T.eq(props.context, { "home", "desk" })
  T.eq(props.tags, { "music" })
  vim.fn.delete(dir, "rf")
end)

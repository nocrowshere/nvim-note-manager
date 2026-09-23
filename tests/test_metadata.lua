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

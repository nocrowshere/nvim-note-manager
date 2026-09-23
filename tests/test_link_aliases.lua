local T = _G.NMTEST
local link_aliases = require("note-manager.link_aliases")
local index = require("note-manager.index")

T.test("maps link display text onto their target notes", function()
  local files = {
    { rel = "A.md", path = "/v/A.md" },
    { rel = "B.md", path = "/v/B.md" },
    { rel = "L.md", path = "/v/L.md" },
  }
  local idx = index.build({
    { data = { path = "/v/A.md", rel = "A.md", aliases = {} } },
    { data = { path = "/v/B.md", rel = "B.md", aliases = {} } },
    { data = { path = "/v/L.md", rel = "L.md", aliases = {} } },
  })
  local data = {
    files = {
      ["A.md"] = { links = {} },
      ["B.md"] = { links = {} },
      ["L.md"] = {
        links = {
          { lm = 1, f = "A", d = "Alpha Display" },
          { lm = 2, f = "A", d = "Intro Alias" },
          { lm = 3, f = "B", d = "Bee" },
          { lm = 4, f = "A", d = "alpha display" }, -- deduped, case-insensitive
        },
      },
    },
  }

  local map = link_aliases.build(files, data, idx)
  T.eq(map["/v/A.md"], { "Alpha Display", "Intro Alias" })
  T.eq(map["/v/B.md"], { "Bee" })
end)

T.test("ignores links with no display text", function()
  local files = { { rel = "A.md", path = "/v/A.md" }, { rel = "L.md", path = "/v/L.md" } }
  local idx = index.build({
    { data = { path = "/v/A.md", rel = "A.md", aliases = {} } },
    { data = { path = "/v/L.md", rel = "L.md", aliases = {} } },
  })
  local data = { files = { ["A.md"] = { links = {} }, ["L.md"] = { links = { { lm = 1, f = "A" } } } } }
  T.eq(link_aliases.build(files, data, idx), {})
end)

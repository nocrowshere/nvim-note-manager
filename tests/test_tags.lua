local T = _G.NMTEST
local tags = require("note-manager.tags")

T.test("normalizes tags", function()
  T.eq(tags.normalize("#Music/Analysis"), "music/analysis")
  T.eq(tags.normalize("  music/analysis/  "), "music/analysis")
end)

T.test("parses a query into text and tag filters", function()
  local text, filters = tags.parse_query("#music/analysis foo bar")
  T.eq(text, "foo bar")
  T.eq(filters, { "music/analysis" })

  local text2, filters2 = tags.parse_query("foo #a #b baz")
  T.eq(text2, "foo baz")
  T.eq(filters2, { "a", "b" })
end)

T.test("keeps a lone '#' as text", function()
  local text, filters = tags.parse_query("# foo")
  T.eq(text, "# foo")
  T.eq(filters, {})
end)

T.test("an empty filter set matches anything", function()
  T.truthy(tags.matches({ "music" }, {}))
  T.truthy(tags.matches({}, {}))
end)

T.test("matches exact tags and subtags", function()
  T.truthy(tags.matches({ "music" }, { "music" }))
  T.truthy(tags.matches({ "music/analysis" }, { "music" }))
  T.truthy(tags.matches({ "music/analysis/2024" }, { "music" }))
  T.truthy(tags.matches({ "music/analysis" }, { "music/analysis" }))
end)

T.test("does not match sibling tags sharing a prefix", function()
  T.falsy(tags.matches({ "musical" }, { "music" }))
  T.falsy(tags.matches({ "music" }, { "music/analysis" }))
end)

T.test("ANDs multiple filters", function()
  T.truthy(tags.matches({ "music/analysis", "todo" }, { "music", "todo" }))
  T.falsy(tags.matches({ "music/analysis" }, { "music", "todo" }))
end)

T.test("is case-insensitive", function()
  T.truthy(tags.matches({ "Music/Analysis" }, { "music" }))
  T.truthy(tags.matches({ "music" }, { "MUSIC" }))
end)

T.test("does not match a partial tag", function()
  T.falsy(tags.matches({ "music/analysis" }, { "musi" }))
  T.falsy(tags.matches({ "music" }, { "mus" }))
end)

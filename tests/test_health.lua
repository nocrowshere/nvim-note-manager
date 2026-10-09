local T = _G.NMTEST
local health = require("note-manager.health")

local function tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

local function write(dir, rel, lines)
  vim.fn.writefile(lines, dir .. "/" .. rel)
end

local function cleanup(dir)
  vim.fn.delete(dir, "rf")
end

T.test("counts orphans, untagged and auto-hub candidates", function()
  local dir = tmpdir()
  write(dir, "Hub.md", {
    "# Hub",
    "[[A]]",
    "[[B]]",
    "[[C]]",
    "[[D]]",
    "[[E]]",
    "[[F]]",
    "[[G]]",
    "[[H]]",
    "[[I]]",
  })
  for _, n in ipairs({ "A", "B", "C", "D", "E", "F", "G", "H", "I" }) do
    write(dir, n .. ".md", { "# " .. n })
  end
  health.invalidate()

  local m = health.metrics(dir)
  T.eq(m.total, 10)
  T.eq(m.orphans, 1, "only the hub has no incoming links")
  T.eq(m.untagged, 10)
  T.eq(m.broken, 0)
  T.eq(#m.auto_hub, 1)
  T.eq(m.auto_hub[1].rel, "Hub.md")
  T.eq(m.auto_hub[1].links, 9)

  cleanup(dir)
end)

T.test("counts broken link targets", function()
  local dir = tmpdir()
  write(dir, "A.md", { "# A", "[[Missing Note]]" })
  health.invalidate()

  local m = health.metrics(dir)
  T.eq(m.broken, 1)

  cleanup(dir)
end)

T.test("counts split candidates and unextracted references", function()
  local dir = tmpdir()
  local big = { "# Big" }
  for i = 1, 500 do
    big[#big + 1] = "line " .. i .. " with enough text to exceed the size threshold"
  end
  write(dir, "Big.md", big)
  write(dir, "Small.md", { "# Small" })
  write(dir, "Unref.md", { "---", "tags: [reference/unextracted]", "---", "# U" })

  health.invalidate()
  local m = health.metrics(dir)
  T.truthy(m.split >= 1, "the big note is a split candidate")
  T.eq(m.unextracted, 1)

  cleanup(dir)
end)

T.test("ignores image links for auto-hub candidates", function()
  local dir = tmpdir()
  -- A gallery of image embeds is not a hub.
  local gallery = { "# Gallery" }
  for i = 1, 10 do
    gallery[#gallery + 1] = "![[" .. i .. ".png]]"
  end
  write(dir, "Gallery.md", gallery)

  -- A real hub links to notes.
  local hub = { "# Hub" }
  for i = 1, 8 do
    hub[#hub + 1] = "[[" .. i .. "]]"
    write(dir, i .. ".md", { "# " .. i })
  end
  write(dir, "Hub.md", hub)

  health.invalidate()
  local m = health.metrics(dir)
  local candidates = {}
  for _, c in ipairs(m.auto_hub) do
    candidates[c.rel] = true
  end
  T.truthy(candidates["Hub.md"], "a note linking to 8 notes is a candidate")
  T.falsy(candidates["Gallery.md"], "image embeds do not make a hub")

  cleanup(dir)
end)

T.test("index_exclude_tag suppresses auto-hub candidates", function()
  local dir = tmpdir()
  local hub = { "---", "tags: [no-index]", "---", "# Hub" }
  for i = 1, 8 do
    hub[#hub + 1] = "[[" .. i .. "]]"
    write(dir, i .. ".md", { "# " .. i })
  end
  write(dir, "Hub.md", hub)

  health.invalidate()
  local m = health.metrics(dir)
  for _, c in ipairs(m.auto_hub) do
    T.falsy(c.rel == "Hub.md", "an opted-out note is not suggested")
  end

  cleanup(dir)
end)

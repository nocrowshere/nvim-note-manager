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

local T = _G.NMTEST
local history = require("note-manager.history")
local config = require("note-manager.config")

local function tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

T.test("records views and edits and ranks by score", function()
  local dir = tmpdir()
  history.clear(dir)
  local t = 1_000_000
  history.record(dir, "A.md", "view", t)
  history.record(dir, "B.md", "view", t)
  history.record(dir, "B.md", "view", t + 1)
  history.record(dir, "A.md", "edit", t + 2)

  local list = history.list(dir, { now = t + 2 })
  T.eq(list[1].rel, "A.md", "edit weight beats two views")
  T.eq(list[2].rel, "B.md")
  T.eq(list[1].views, 1)
  T.eq(list[1].edits, 1)
  T.eq(list[2].views, 2)

  vim.fn.delete(dir, "rf")
end)

T.test("scores halve each half-life", function()
  local dir = tmpdir()
  history.clear(dir)
  local t = 1_000_000
  history.record(dir, "A.md", "view", t)

  local s0 = history.list(dir, { now = t })[1].score
  local s1 = history.list(dir, { now = t + config.get().history_halflife_days * 86400 })[1].score
  T.truthy(s1 < s0)
  T.truthy(math.abs(s1 - s0 / 2) < 1e-9, "half-life halves the score")

  vim.fn.delete(dir, "rf")
end)

T.test("recent_limit trims the list", function()
  local dir = tmpdir()
  history.clear(dir)
  for i = 1, 5 do
    history.record(dir, ("N%d.md"):format(i), "view", 1_000_000 + i)
  end
  T.eq(#history.list(dir, { now = 1_000_006, limit = 3 }), 3)
  vim.fn.delete(dir, "rf")
end)

T.test("rename moves the entry to the new path", function()
  local dir = tmpdir()
  history.clear(dir)
  history.record(dir, "Old.md", "view", 1_000_000)
  history.rename(dir, "Old.md", "New.md")
  local files = history.load(dir).files
  T.falsy(files["Old.md"])
  T.truthy(files["New.md"])
  vim.fn.delete(dir, "rf")
end)

T.test("history_max_entries evicts the lowest scores", function()
  local dir = tmpdir()
  history.clear(dir)
  local prev = config.get().history_max_entries
  config.get().history_max_entries = 2
  history.record(dir, "A.md", "view", 1_000_000)
  history.record(dir, "B.md", "view", 1_000_001)
  history.record(dir, "C.md", "view", 1_000_002)
  config.get().history_max_entries = prev

  local count = 0
  for _ in pairs(history.load(dir).files) do
    count = count + 1
  end
  T.eq(count, 2)
  T.falsy(history.load(dir).files["A.md"], "lowest score evicted")
  vim.fn.delete(dir, "rf")
end)

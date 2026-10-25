local T = _G.NMTEST
local review = require("note-manager.review")
local fm = require("note-manager.frontmatter")

local function tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

local function write(dir, rel, lines)
  vim.fn.writefile(lines, dir .. "/" .. rel)
end

local function cleanup(dir)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

T.test("due_notes includes unscheduled, excludes complete/index/hidden/future", function()
  local dir = tmpdir()
  write(dir, "Plain.md", { "---", "tags: [x]", "---", "# Plain" })
  write(dir, "Past.md", { "---", "tags: [x]", "due: 2000-01-01", "---", "# Past" })
  write(dir, "Future.md", { "---", "tags: [x]", "due: 2999-01-01", "---", "# Future" })
  write(dir, "Done.md", { "---", "tags: [complete]", "---", "# Done" })
  write(dir, "Hub.md", { "---", "tags: [index]", "---", "# Hub" })
  write(dir, "Old.md", { "---", "tags: [relic]", "---", "# Old" })
  write(dir, "Todo.md", { "---", "tags: [todo]", "---", "# Todo" })

  local rels = {}
  for _, e in ipairs(review.due_notes(dir, { limit = 0 })) do
    rels[e.rel] = true
  end
  T.truthy(rels["Plain.md"], "unscheduled note is due")
  T.truthy(rels["Past.md"], "past-due note is due")
  T.falsy(rels["Future.md"], "future note is not due")
  T.falsy(rels["Done.md"], "complete is excluded")
  T.falsy(rels["Hub.md"], "index is excluded")
  T.falsy(rels["Old.md"], "relic (hidden) is excluded")
  T.falsy(rels["Todo.md"], "todo notes are excluded")

  cleanup(dir)
end)

T.test("todo toggles and complete clears todo", function()
  local dir = tmpdir()
  write(dir, "A.md", { "---", "tags: [x, complete]", "---", "# A" })
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/A.md"))
  local buf = vim.api.nvim_get_current_buf()

  review.todo(buf)
  T.eq(fm.get(buf, "tags"), "[x, todo]", "adding todo clears complete")
  local rels = {}
  for _, e in ipairs(review.due_notes(dir, { limit = 0 })) do
    rels[e.rel] = true
  end
  T.falsy(rels["A.md"], "todo note is out of review")

  review.todo(buf)
  T.eq(fm.get(buf, "tags"), "[x]", "todo toggles off")
  rels = {}
  for _, e in ipairs(review.due_notes(dir, { limit = 0 })) do
    rels[e.rel] = true
  end
  T.truthy(rels["A.md"], "finished note is reviewable")

  review.todo(buf)
  review.rate("complete", buf)
  T.eq(fm.get(buf, "tags"), "[x, complete]", "complete clears todo")

  cleanup(dir)
end)

T.test("rate schedules the current note", function()
  local dir = tmpdir()
  write(dir, "A.md", { "---", "tags: [x]", "---", "# A" })
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/A.md"))
  local buf = vim.api.nvim_get_current_buf()

  review.rate("medium", buf)
  T.eq(fm.get(buf, "interval"), "3")
  T.eq(fm.get(buf, "reps"), "1")
  T.truthy(fm.get(buf, "due"), "due set")

  review.rate("hard", buf)
  T.eq(fm.get(buf, "interval"), "1")
  T.eq(fm.get(buf, "reps"), "2")

  cleanup(dir)
end)

T.test("rate complete adds the tag", function()
  local dir = tmpdir()
  write(dir, "A.md", { "---", "tags: [x]", "---", "# A" })
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/A.md"))
  local buf = vim.api.nvim_get_current_buf()

  review.rate("complete", buf)
  T.eq(fm.get(buf, "tags"), "[x, complete]")

  cleanup(dir)
end)

T.test("excludes reference notes (and their markers) from the queue", function()
  local dir = tmpdir()
  write(dir, "Ref.md", { "---", "tags: [reference]", "---", "# Ref" })
  write(dir, "Unref.md", { "---", "tags: [reference/unextracted]", "---", "# Unref" })
  write(dir, "Plain.md", { "---", "tags: [x]", "---", "# Plain" })

  local rels = {}
  for _, e in ipairs(review.due_notes(dir, { limit = 0 })) do
    rels[e.rel] = true
  end
  T.falsy(rels["Ref.md"], "reference excluded")
  T.falsy(rels["Unref.md"], "reference/unextracted excluded by prefix")
  T.truthy(rels["Plain.md"], "plain note still due")

  cleanup(dir)
end)

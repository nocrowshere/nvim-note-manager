local T = _G.NMTEST
local tasks = require("note-manager.tasks")
local kanban = require("note-manager.kanban")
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
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

local function open(path)
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  return vim.api.nvim_get_current_buf()
end

T.test("registers the task commands", function()
  T.eq(vim.fn.exists(":NoteTodo"), 2)
  T.eq(vim.fn.exists(":NoteTasks"), 2)
end)

T.test("collects tasks, health and the linked kanban board", function()
  local dir = tmpdir()
  write(dir, "Todo.md", { "---", "tags: [todo]", "---", "# Todo" })
  write(dir, "Plain.md", { "---", "tags: [x]", "---", "# Plain" })
  write(dir, "Inline.md", {
    "# Inline",
    "- [ ] task one",
    "- [x] done",
    "```",
    "- [ ] ignored in code",
    "```",
  })
  write(dir, "Ref.md", { "---", "tags: [reference/unextracted]", "---", "# Ref" })
  write(dir, "Broken.md", { "# Broken", "[[Missing]]" })
  local big = { "# Big" }
  for i = 1, 500 do
    big[#big + 1] = "line " .. i .. " with enough text to exceed the split threshold"
  end
  write(dir, "Big.md", big)
  local hub = { "# Hub" }
  for i = 1, 8 do
    hub[#hub + 1] = "[[" .. i .. "]]"
    write(dir, i .. ".md", { "# " .. i })
  end
  write(dir, "Hub.md", hub)
  write(dir, "Game.md", { "# Game", "[[Game Kanban]]" })
  write(dir, "Game Kanban.md", {
    "---",
    "tags: [kanban]",
    "---",
    "# Game Kanban",
    "",
    "> Part of [[Game]]",
    "",
    "## Todo",
    "- [ ] open one #p",
    "    - [ ] sub",
    "- [ ] open two",
    "## Done",
    "- [x] closed",
  })

  local buf = open(dir .. "/Game.md")
  health.invalidate()
  tasks.invalidate()
  local m = tasks.metrics(dir, buf)
  T.eq(m.todo_count, 1, "todo notes")
  T.eq(m.inline_count, 1, "one unchecked inline task")
  T.eq(m.unextracted, 1, "unextracted reference")
  T.eq(m.split, 1, "split candidate")
  T.eq(m.hubs, 1, "hub candidate")
  T.eq(m.kanban_total, 2, "open kanban cards")
  T.eq(m.kanban_priority, 1, "priority card")
  T.eq(m.kanban[1].name, "Game Kanban")
  T.eq(#m.health.broken_list, 1, "broken link entry")

  local cats = tasks.categories(dir, buf)
  local by_kind = {}
  for _, c in ipairs(cats) do
    by_kind[c.kind] = c
  end
  T.eq(by_kind.todo.count, 1)
  T.eq(by_kind.inline.count, 1)
  T.eq(by_kind.kanban.count, 2)
  T.truthy(by_kind.kanban.label:find("Game Kanban", 1, true))
  T.eq(by_kind.broken.count, 1)
  T.truthy(by_kind.review.count > 0)

  local old_select = vim.ui.select
  local menu
  vim.ui.select = function(items, _, cb)
    menu = items
    cb(nil)
  end
  tasks.pick({ root = dir, bufnr = buf })
  vim.ui.select = old_select
  T.truthy(menu, "category menu built")
  T.truthy(#menu >= 12, "all categories present")

  local inline = tasks.entries(dir, "inline")
  T.eq(#inline, 1)
  T.eq(inline[1].text, "task one")
  T.truthy(inline[1].lnum > 1, "line recorded")

  local broken = tasks.entries(dir, "broken")
  T.eq(#broken, 1)
  T.eq(broken[1].target, "Missing")
  T.truthy(broken[1].lnum > 1)

  local cards = kanban.open_cards(dir .. "/Game Kanban.md")
  T.eq(#cards, 2, "done and Done-column cards skipped")
  T.eq(cards[1].text, "open one")
  T.eq(cards[1].subtasks_total, 1)
  T.eq(cards[1].priority, true)

  local lines = tasks.lines(dir, buf)
  local text = ""
  for _, line in ipairs(lines) do
    for _, chunk in ipairs(line) do
      text = text .. chunk[1]
    end
    text = text .. "\n"
  end
  T.truthy(text:find("Things to do", 1, true))
  T.truthy(text:find("Vault health", 1, true))
  T.truthy(text:find("kanban Game Kanban", 1, true))
  T.truthy(text:find("2 open", 1, true))

  local boards = kanban.boards_for_note(buf)
  T.eq(#boards, 1)
  T.eq(boards[1], dir .. "/Game Kanban.md")

  local plain = open(dir .. "/Plain.md")
  T.eq(#kanban.boards_for_note(plain), 0, "no board without a link")
  T.eq(tasks.metrics(dir, plain).kanban_total, 0)

  tasks.invalidate()
  health.invalidate()
  cleanup(dir)
end)

T.test("uses only the boards linked from the current note", function()
  local dir = tmpdir()
  local function board(rel, card)
    write(dir, rel, {
      "---",
      "tags: [kanban]",
      "---",
      "# " .. rel:gsub("%.md$", ""),
      "",
      "## Todo",
      "- [ ] " .. card,
    })
  end
  board("A Kanban.md", "a card")
  board("B Kanban.md", "b card")
  board("C Kanban.md", "c card")
  write(dir, "Note.md", { "# Note", "[[A Kanban]]", "[[B Kanban]]" })
  write(dir, "Other.md", { "# Other" })

  local buf = open(dir .. "/Note.md")
  tasks.invalidate()
  local boards = kanban.boards_for_note(buf)
  T.eq(#boards, 2, "only linked boards")
  local names = {}
  for _, path in ipairs(boards) do
    names[vim.fn.fnamemodify(path, ":t:r")] = true
  end
  T.truthy(names["A Kanban"])
  T.truthy(names["B Kanban"])
  T.falsy(names["C Kanban"])

  local m = tasks.metrics(dir, buf)
  T.eq(#m.kanban, 2)
  T.eq(m.kanban_total, 2, "one open card on each linked board")

  local cats = tasks.categories(dir, buf)
  local kanban_cats = 0
  for _, c in ipairs(cats) do
    if c.kind == "kanban" then
      kanban_cats = kanban_cats + 1
    end
  end
  T.eq(kanban_cats, 2)

  local other = open(dir .. "/Other.md")
  T.eq(#kanban.boards_for_note(other), 0, "unlinked note has no board")
  tasks.invalidate()
  cleanup(dir)
end)

T.test("opens a board at a specific card", function()
  local dir = tmpdir()
  local path = dir .. "/Board.md"
  write(dir, "Board.md", {
    "---",
    "tags: [kanban]",
    "---",
    "# Board",
    "",
    "## Todo",
    "- [ ] one",
    "- [ ] two",
    "## Doing",
    "- [ ] three",
  })

  kanban.open(path, { col = 2, row = 1 })
  local state = kanban._state()
  T.truthy(state)
  T.eq(state.col, 2)
  T.eq(state.row, 1)
  T.eq(state.model.columns[2].cards[1].text, "three")
  kanban.close()

  cleanup(dir)
end)

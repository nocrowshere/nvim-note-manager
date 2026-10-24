local T = _G.NMTEST
local kanban = require("note-manager.kanban")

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

T.test("parses columns, cards and subtasks", function()
  local lines = {
    "---",
    "tags: [kanban]",
    "---",
    "",
    "# Board",
    "",
    "> Part of [[Note]]",
    "",
    "## Backlog",
    "- [ ] one #e",
    "- [ ] two",
    "    - [ ] step",
    "## Done",
    "- [x] done",
  }
  local model = kanban.parse(lines)
  T.eq(#model.columns, 2)
  T.eq(model.title, "Board")
  T.eq(model.columns[1].name, "Backlog")
  T.eq(#model.columns[1].cards, 2)
  T.eq(model.columns[1].cards[1].text, "one #e")
  T.eq(model.columns[1].cards[2].subtasks[1].text, "step")
  T.eq(model.columns[2].cards[1].done, true)

  local out = kanban.format(model)
  local again = kanban.parse(out)
  T.eq(again.columns[1].cards[1].text, "one #e")
  T.eq(again.columns[1].cards[2].subtasks[1].text, "step")
  T.eq(again.columns[2].cards[1].done, true)
end)

T.test("creates a board and links both ways", function()
  local dir = tmpdir()
  write(dir, "Note.md", { "# Note", "text" })
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Note.md"))
  local buf = vim.api.nvim_get_current_buf()

  local path = kanban.create({ bufnr = buf })
  T.eq(path, dir .. "/Note Kanban.md", "named <Note> Kanban.md")

  local board = table.concat(vim.fn.readfile(path), "\n")
  T.truthy(board:find("# Note Kanban", 1, true), "title")
  T.truthy(board:find("Part of [[Note]]", 1, true), "back-link")
  T.truthy(board:find("## Backlog", 1, true), "columns")

  local note = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
  T.truthy(note:find("[[Note Kanban]]", 1, true), "forward link")

  cleanup(dir)
end)

T.test("creates a child board from a card", function()
  local dir = tmpdir()
  write(dir, "Kanban.md", {
    "---",
    "tags: [kanban]",
    "---",
    "# Kanban",
    "",
    "## Todo",
    "- [ ] Fix bugs #h",
    "## Done",
  })
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Kanban.md"))
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 7, 0 })

  local path = kanban.child({ bufnr = buf })
  T.eq(path, dir .. "/Fix bugs Kanban.md", "child board named from the card")
  T.eq(
    vim.api.nvim_buf_get_lines(buf, 6, 7, false)[1],
    "- [ ] [[Fix bugs Kanban|Fix bugs #h]]",
    "card links the child"
  )
  local child = table.concat(vim.fn.readfile(path), "\n")
  T.truthy(child:find("Part of [[Kanban]]", 1, true), "child back-link")

  cleanup(dir)
end)

T.test("moves, toggles and deletes cards in the model", function()
  local model = kanban.parse({
    "## Todo",
    "- [ ] one #e",
    "- [ ] two",
    "## Doing",
    "## Done",
  })

  local col, row = kanban.move_card(model, 1, 1, 1, 0)
  T.eq(col, 2, "moved to Doing")
  T.eq(row, 1, "appended to Doing")
  T.eq(model.columns[1].cards[1].text, "two", "Todo keeps the other card")

  T.eq(kanban.toggle_done(model, 2, 1), true, "toggled done")
  col, row = kanban.move_card(model, 2, 1, 1, 0)
  T.eq(col, 3, "moved to Done")
  T.eq(model.columns[3].cards[1].done, true, "Done marks the card done")

  col, row = kanban.move_card(model, 3, 1, -1, 0)
  T.eq(col, 2, "moved out of Done")
  T.eq(model.columns[2].cards[1].done, false, "leaving Done clears the flag")

  T.eq(kanban.add_card(model, 2, "three"), 2, "added a card")
  col, row = kanban.move_card(model, 2, 1, 0, 1)
  T.eq(col, 2, "reordered within a column")
  T.eq(row, 2, "moved down")
  T.eq(model.columns[2].cards[2].text, "one #e", "swapped cards")

  T.eq(kanban.delete_card(model, 2, 1), 1, "deleted a card")
  T.eq(#model.columns[2].cards, 1, "one card remains")
  T.truthy(kanban.edit_card(model, 2, 1, "uno"), "edited a card")
  T.eq(model.columns[2].cards[1].text, "uno", "new text")
end)

T.test("groups #p cards at the top, including combined tags", function()
  local model = kanban.parse({
    "## Todo",
    "- [ ] normal",
    "- [ ] priority #p",
    "- [ ] easy #e",
    "- [ ] easy priority #ep",
    "- [ ] hard priority #hp",
    "- [ ] priority easy #pe",
    "- [ ] priority hard #ph",
    "- [ ] #p at start",
    "- [ ] project #project",
    "- [ ] [[Child|linked #p]]",
    "- [ ] separate #p #e",
  })
  kanban.normalize(model)

  local expected = {
    "priority #p",
    "easy priority #ep",
    "hard priority #hp",
    "priority easy #pe",
    "priority hard #ph",
    "#p at start",
    "[[Child|linked #p]]",
    "separate #p #e",
    "normal",
    "easy #e",
    "project #project",
  }
  T.eq(#model.columns[1].cards, #expected)
  for i, text in ipairs(expected) do
    T.eq(model.columns[1].cards[i].text, text, "row " .. i)
  end
end)

T.test("priority cards cannot be displaced by row moves", function()
  local model = kanban.parse({
    "## Todo",
    "- [ ] P1 #p",
    "- [ ] P2 #pe",
    "- [ ] N1",
    "- [ ] N2",
  })
  kanban.normalize(model)

  local col, row = kanban.move_card(model, 1, 3, 0, -1)
  T.eq(col, 1)
  T.eq(row, 3, "N1 stays below priority cards")
  T.eq(model.columns[1].cards[3].text, "N1")

  col, row = kanban.move_card(model, 1, 2, 0, 1)
  T.eq(col, 1)
  T.eq(row, 2, "P2 stays above non-priority cards")
  T.eq(model.columns[1].cards[2].text, "P2 #pe")

  col, row = kanban.move_card(model, 1, 2, 0, -1)
  T.eq(row, 1, "P2 moves above P1")
  T.eq(model.columns[1].cards[1].text, "P2 #pe")

  col, row = kanban.move_card(model, 1, 4, 0, -1)
  T.eq(row, 3, "N2 moves above N1")
  T.eq(model.columns[1].cards[3].text, "N2")
end)

T.test("adding or editing a priority card returns its sorted row", function()
  local model = kanban.parse({
    "## Todo",
    "- [ ] P1 #p",
    "- [ ] N1",
  })
  kanban.normalize(model)

  T.eq(kanban.add_card(model, 1, "new #p"), 2)
  T.eq(model.columns[1].cards[2].text, "new #p")
  T.eq(model.columns[1].cards[3].text, "N1")

  T.eq(kanban.add_card(model, 1, "normal"), 4)
  T.eq(kanban.edit_card(model, 1, 4, "now #p"), 3, "edited card joins priority")
  T.eq(model.columns[1].cards[3].text, "now #p")
  T.eq(model.columns[1].cards[4].text, "N1")
end)

T.test("opens the floating board with columns and cards", function()
  local dir = tmpdir()
  write(dir, "Kanban.md", {
    "---",
    "tags: [kanban]",
    "---",
    "# Kanban",
    "",
    "## Todo",
    "- [ ] one #e",
    "- [ ] two",
    "    - [ ] step",
    "## Doing",
    "- [ ] three",
  })

  local buf = kanban.open(dir .. "/Kanban.md")
  T.truthy(buf, "board opened")
  local state = kanban._state()
  T.truthy(state, "state exists")
  T.eq(state.model.columns[1].name, "Todo")
  T.eq(state.model.columns[2].name, "Doing")
  T.eq(state.col, 1, "starts in the first column")
  T.eq(state.row, 1, "starts on the first card")
  T.eq(vim.api.nvim_win_get_config(0).relative, "editor", "floating window")

  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  T.truthy(lines[1]:find("Todo (2)", 1, true), "Todo header")
  T.truthy(lines[1]:find("Doing (1)", 1, true), "Doing header")
  T.truthy(lines[2]:find("[ ] one", 1, true), "first card")
  T.truthy(not lines[2]:find("#e", 1, true), "board tag hidden")
  T.truthy(lines[2]:find("[ ] three", 1, true), "other column's card")
  T.truthy(lines[3]:find("0/1", 1, true), "subtask progress")

  kanban.close()
  T.eq(kanban._state(), nil, "closed")
  cleanup(dir)
end)

T.test("renders custom column names", function()
  local dir = tmpdir()
  write(dir, "Kanban.md", {
    "---",
    "tags: [kanban]",
    "---",
    "# Game",
    "",
    "## Bugs",
    "- [ ] crash",
    "## Polish",
    "- [ ] shine",
  })

  local buf = kanban.open(dir .. "/Kanban.md")
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  T.truthy(lines[1]:find("Bugs (1)", 1, true), "Bugs column")
  T.truthy(lines[1]:find("Polish (1)", 1, true), "Polish column")
  T.truthy(lines[2]:find("crash", 1, true), "bug card")
  T.truthy(lines[2]:find("shine", 1, true), "polish card")
  kanban.close()
  cleanup(dir)
end)

T.test("renders priority cards first and highlights them", function()
  local dir = tmpdir()
  local path = dir .. "/Kanban.md"
  write(dir, "Kanban.md", {
    "---",
    "tags: [kanban]",
    "---",
    "# Kanban",
    "",
    "## Todo",
    "- [ ] normal",
    "- [ ] urgent #pe",
    "- [ ] later #h",
  })

  local buf = kanban.open(path)
  local state = kanban._state()
  T.eq(state.model.columns[1].cards[1].text, "urgent #pe", "priority first")
  T.eq(state.model.columns[1].cards[2].text, "normal", "normal second")
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  T.truthy(lines[2]:find("urgent", 1, true), "rendered first")
  T.truthy(not lines[2]:find("#pe", 1, true), "priority tag hidden")
  T.truthy(lines[3]:find("normal", 1, true), "rendered second")

  local marks = vim.api.nvim_buf_get_extmarks(buf, state.ns, 0, -1, { details = true })
  local groups = {}
  for _, mark in ipairs(marks) do
    groups[mark[4].hl_group] = true
  end
  T.truthy(groups.NoteKanbanTextBold, "priority text is bold")
  T.truthy(groups.NoteKanbanTextEasy, "effort text colour")

  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("n", true, false, true), "x", false)
  local saved = table.concat(vim.fn.readfile(path), "\n")
  T.truthy(
    saved:find("## Todo\n- [x] urgent #pe\n- [ ] normal", 1, true),
    "sorted when saved"
  )

  kanban.close()
  cleanup(dir)
end)

T.test("hides board tags and colours the task text", function()
  local dir = tmpdir()
  local path = dir .. "/Kanban.md"
  write(dir, "Kanban.md", {
    "---",
    "tags: [kanban]",
    "---",
    "# Kanban",
    "",
    "## Todo",
    "- [ ] normal",
    "- [ ] easy #e",
    "- [ ] hard #h",
    "- [ ] priority #p",
    "- [ ] pe #pe",
    "- [ ] ph #ph",
    "- [ ] hp #hp",
    "- [ ] ep #ep",
    "- [ ] keep #project",
  })

  local function has_view_tag(text, token)
    return (" " .. text .. " "):find("%s" .. vim.pesc("#" .. token) .. "%s") ~= nil
  end

  local buf = kanban.open(path)
  local state = kanban._state()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local view = table.concat(lines, "\n")
  for _, token in ipairs({ "p", "e", "h", "pe", "ph", "hp", "ep" }) do
    T.truthy(not has_view_tag(view, token), "#" .. token .. " hidden")
  end
  T.truthy(view:find("#project", 1, true), "other tags stay")

  T.eq(state.model.columns[1].cards[1].text, "priority #p")
  T.eq(state.model.columns[1].cards[2].text, "pe #pe")
  T.eq(state.model.columns[1].cards[3].text, "ph #ph")
  T.eq(state.model.columns[1].cards[4].text, "hp #hp")
  T.eq(state.model.columns[1].cards[5].text, "ep #ep")

  local marks = vim.api.nvim_buf_get_extmarks(buf, state.ns, 0, -1, { details = true })
  local groups = {}
  for _, mark in ipairs(marks) do
    groups[mark[4].hl_group] = true
  end
  T.truthy(groups.NoteKanbanTextPriority, "priority-only red")
  T.truthy(groups.NoteKanbanTextEasy, "easy blue")
  T.truthy(groups.NoteKanbanTextHard, "hard amber")
  T.truthy(groups.NoteKanbanTextBold, "priority bold")

  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("n", true, false, true), "x", false)
  local saved = table.concat(vim.fn.readfile(path), "\n")
  T.truthy(saved:find("priority #p", 1, true), "source keeps tags")
  T.truthy(saved:find("pe #pe", 1, true), "source keeps combined tags")
  kanban.close()

  local config = require("note-manager.config").get()
  local old = config.kanban_hide_tags
  config.kanban_hide_tags = false
  local buf2 = kanban.open(path)
  local shown = table.concat(vim.api.nvim_buf_get_lines(buf2, 0, -1, false), "\n")
  T.truthy(has_view_tag(shown, "pe"), "tags shown when disabled")
  kanban.close()
  config.kanban_hide_tags = old

  cleanup(dir)
end)

T.test("edits inline subtasks from the popup", function()
  local dir = tmpdir()
  local path = dir .. "/Kanban.md"
  write(dir, "Kanban.md", {
    "---",
    "tags: [kanban]",
    "---",
    "# Kanban",
    "",
    "## Todo",
    "- [ ] card #p",
    "    - [ ] one",
    "    - [x] two",
    "## Done",
  })

  local old_input, old_confirm = vim.ui.input, vim.fn.confirm
  local board
  local ok, err = pcall(function()
    board = kanban.open(path)
    local function feed(keys)
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false)
    end

    feed("s")
    T.truthy(vim.api.nvim_get_current_buf() ~= board, "popup focused")
    T.eq(vim.api.nvim_win_get_config(0).relative, "editor")
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    T.truthy(lines[1]:find("[ ] one", 1, true), "first subtask")
    T.truthy(lines[2]:find("[x] two", 1, true), "done subtask")

    feed("n")
    local saved = table.concat(vim.fn.readfile(path), "\n")
    T.truthy(saved:find("    - [x] one", 1, true), "toggle saved")
    local board_line = vim.api.nvim_buf_get_lines(board, 1, 2, false)[1]
    T.truthy(board_line:find("2/2", 1, true), "card progress updated")

    feed("j")
    T.eq(vim.api.nvim_win_get_cursor(0)[1], 2, "moved to second subtask")

    vim.ui.input = function(_, cb)
      cb("three")
    end
    feed("a")
    saved = table.concat(vim.fn.readfile(path), "\n")
    T.truthy(saved:find("    - [ ] three", 1, true), "add saved")

    vim.ui.input = function(_, cb)
      cb("three edited")
    end
    feed("e")
    saved = table.concat(vim.fn.readfile(path), "\n")
    T.truthy(saved:find("    - [ ] three edited", 1, true), "edit saved")

    vim.fn.confirm = function()
      return 1
    end
    feed("d")
    saved = table.concat(vim.fn.readfile(path), "\n")
    T.truthy(not saved:find("three edited", 1, true), "delete saved")

    feed("q")
    T.eq(vim.api.nvim_get_current_buf(), board, "back on the board")
    kanban.close()
  end)
  vim.ui.input = old_input
  vim.fn.confirm = old_confirm
  pcall(kanban.close)
  cleanup(dir)
  if not ok then
    error(err)
  end
end)

T.test("tired mode dims combined hard tags", function()
  local dir = tmpdir()
  local path = dir .. "/Kanban.md"
  write(dir, "Kanban.md", {
    "---",
    "tags: [kanban]",
    "---",
    "# Kanban",
    "",
    "## Todo",
    "- [ ] hard #ph",
    "- [ ] easy #pe",
  })

  local buf = kanban.open(path)
  local state = kanban._state()
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("x", true, false, true), "x", false)
  local marks = vim.api.nvim_buf_get_extmarks(buf, state.ns, 0, -1, { details = true })
  local function wide_tired(line)
    for _, mark in ipairs(marks) do
      local d = mark[4]
      if mark[2] == line and d.hl_group == "NoteKanbanTired" and d.end_col - mark[3] > 1 then
        return true
      end
    end
    return false
  end
  T.truthy(wide_tired(1), "hard priority card dimmed")
  T.truthy(not wide_tired(2), "easy priority card not dimmed")

  kanban.close()
  cleanup(dir)
end)

T.test("shows child board roll-up progress", function()
  local dir = tmpdir()
  write(dir, "Child.md", {
    "---",
    "tags: [kanban]",
    "---",
    "# Child",
    "",
    "## Todo",
    "- [ ] a",
    "- [x] b",
    "## Done",
    "- [x] c",
  })
  write(dir, "Parent.md", {
    "---",
    "tags: [kanban]",
    "---",
    "# Parent",
    "",
    "## Todo",
    "- [ ] [[Child]]",
    "## Done",
  })

  local buf = kanban.open(dir .. "/Parent.md")
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  T.truthy(lines[2]:find("2/3", 1, true), "roll-up progress")
  kanban.close()
  cleanup(dir)
end)

T.test("moves cards and auto-saves from the board", function()
  local dir = tmpdir()
  local path = dir .. "/Kanban.md"
  write(dir, "Kanban.md", {
    "---",
    "tags: [kanban]",
    "---",
    "# Kanban",
    "",
    "## Todo",
    "- [ ] one #e",
    "- [ ] two",
    "## Doing",
  })

  kanban.open(path)
  local function feed(keys)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false)
  end
  feed("K")
  feed("n")
  local saved = table.concat(vim.fn.readfile(path), "\n")
  T.truthy(saved:find("## Doing\n- [x] one #e", 1, true), "moved, toggled and saved")
  T.truthy(saved:find("## Todo\n- [ ] two", 1, true), "source column saved")

  kanban.close()
  cleanup(dir)
end)

T.test("resolves a board linked from a note", function()
  local dir = tmpdir()
  write(dir, "Board.md", { "---", "tags: [kanban]", "---", "# Board", "## Todo" })
  write(dir, "Note.md", { "# Note", "see [[Board]]" })
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Note.md"))

  T.eq(kanban.resolve(vim.api.nvim_get_current_buf()), dir .. "/Board.md")

  cleanup(dir)
end)

T.test("resolves the current board file", function()
  local dir = tmpdir()
  local path = dir .. "/Board.md"
  write(dir, "Board.md", { "---", "tags: [kanban]", "---", "# Board", "## Todo" })
  vim.cmd("edit " .. vim.fn.fnameescape(path))

  T.eq(kanban.resolve(vim.api.nvim_get_current_buf()), path)

  cleanup(dir)
end)

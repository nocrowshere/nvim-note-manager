local T = _G.NMTEST
local paste = require("note-manager.paste")

local function tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.system({ "git", "-C", dir, "init", "-q" })
  return dir
end

local function cleanup(dir)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

T.test("pastes a clipboard image and inserts an embed", function()
  local dir = tmpdir()
  vim.fn.writefile({ "# Doc", "text" }, dir .. "/Doc.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Doc.md"))
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { 2, 0 })

  local file = paste.paste({ name = "shiny", command = { "printf", "PNGDATA" } })
  T.eq(file, dir .. "/shiny.png")
  T.eq(vim.fn.filereadable(file), 1, "file written")
  T.eq(vim.fn.readfile(file)[1], "PNGDATA", "clipboard bytes written")
  T.truthy(
    vim.api.nvim_buf_get_lines(buf, 0, -1, false)[2]:find("![[shiny.png]]", 1, true),
    "embed inserted at the cursor"
  )

  cleanup(dir)
end)

T.test("pasting honours a subfolder name and creates the directory", function()
  local dir = tmpdir()
  vim.fn.writefile({ "# Doc" }, dir .. "/Doc.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Doc.md"))
  local buf = vim.api.nvim_get_current_buf()

  local file = paste.paste({ name = "assets/pic", command = { "printf", "X" } })
  T.eq(file, dir .. "/assets/pic.png")
  T.eq(vim.fn.filereadable(file), 1)
  T.truthy(
    table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("![[assets/pic.png]]", 1, true),
    "relative embed path"
  )

  cleanup(dir)
end)

T.test("pasting refuses to overwrite an existing image", function()
  local dir = tmpdir()
  vim.fn.writefile({ "# Doc" }, dir .. "/Doc.md")
  vim.fn.writefile({ "OLD" }, dir .. "/dup.png")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Doc.md"))

  local res = paste.paste({ name = "dup", command = { "printf", "NEW" } })
  T.falsy(res)
  T.eq(vim.fn.readfile(dir .. "/dup.png")[1], "OLD", "left untouched")

  cleanup(dir)
end)

T.test("typed image extensions are kept", function()
  local dir = tmpdir()
  vim.fn.writefile({ "# Doc" }, dir .. "/Doc.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Doc.md"))

  local file = paste.paste({ name = "shot.jpg", command = { "printf", "X" } })
  T.eq(file, dir .. "/shot.jpg")

  cleanup(dir)
end)

T.test("a failing clipboard command inserts nothing", function()
  local dir = tmpdir()
  vim.fn.writefile({ "# Doc" }, dir .. "/Doc.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Doc.md"))
  local buf = vim.api.nvim_get_current_buf()

  local res = paste.paste({ name = "nope", command = { "false" } })
  T.falsy(res)
  T.eq(vim.fn.filereadable(dir .. "/nope.png"), 0)
  T.eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "# Doc" }, "no embed inserted")

  cleanup(dir)
end)

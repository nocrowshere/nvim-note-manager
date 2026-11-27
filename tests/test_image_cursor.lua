local T = _G.NMTEST
local image_cursor = require("note-manager.image_cursor")
local images = require("note-manager.images")
local config = require("note-manager.config")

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

T.test("waits before rendering cursor-marked images", function()
  T.eq(config.get().image_cursor_delay, 250)
end)

T.test("finds only cursor-marked image embeds", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    "![[pravo-horo.svg]]",
    "![[pravo-horo.svg#cursor]]",
    "![[photo.png#cursor|300]]",
    "[[pravo-horo.svg#cursor]]",
    "![[Some Note#cursor]]",
  })
  local matches = image_cursor.matches(buf)
  T.eq(#matches, 2)
  T.eq(matches[1].url, "pravo-horo.svg#cursor")
  T.eq(matches[1].range.start_row, 1)
  T.eq(matches[1].range.start_col, 0)
  T.eq(matches[2].url, "photo.png#cursor")
  T.eq(matches[2].range.start_row, 2)
  vim.api.nvim_buf_delete(buf, { force = true })
end)

T.test("keeps cursor-only embeds out of the normal image path", function()
  local dir = tmpdir()
  local note = dir .. "/Note.md"
  local svg = dir .. "/pravo-horo.svg"
  write(dir, "Note.md", { "# Note", "![[pravo-horo.svg#cursor]]" })
  write(dir, "pravo-horo.svg", { '<svg xmlns="http://www.w3.org/2000/svg"></svg>' })

  T.eq(images.resolve(note, "pravo-horo.svg#cursor", nil), nil)
  T.eq(image_cursor.resolve(note, "pravo-horo.svg#cursor", nil), svg)
  cleanup(dir)
end)

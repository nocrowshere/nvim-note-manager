local T = _G.NMTEST
local breadcrumb = require("note-manager.breadcrumb")
local maps = require("note-manager.maps")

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

local function edit_markdown(path)
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].filetype = "markdown"
  return buf
end

local function marks(buf)
  return vim.api.nvim_buf_get_extmarks(buf, breadcrumb.namespace(), 0, -1, { details = true })
end

local function text_of(mark)
  local s = ""
  for _, chunk in ipairs(mark[4].virt_lines[1]) do
    s = s .. chunk[1]
  end
  return s
end

T.test("renders the breadcrumb inside the frontmatter", function()
  local dir = tmpdir()
  write(dir, "Index.md", { "---", "tags: [index]", "---", "[[A]]" })
  write(dir, "A.md", { "---", "tags: [x]", "---", "# A" })
  maps.invalidate()

  local buf = edit_markdown(dir .. "/A.md")
  breadcrumb.render(buf)

  local m = marks(buf)
  T.eq(#m, 1, "one breadcrumb extmark")
  T.eq(m[1][2], 0, "on the opening frontmatter line")
  T.falsy(m[1][4].virt_lines_above, "drawn below the line")
  T.truthy(text_of(m[1]):find("Index", 1, true), "shows the parent index")

  breadcrumb.render(buf)
  T.eq(#marks(buf), 1, "no duplicate on re-render")

  cleanup(dir)
end)

T.test("falls back to the bottom without frontmatter", function()
  local dir = tmpdir()
  write(dir, "Index.md", { "---", "tags: [index]", "---", "[[A]]" })
  write(dir, "A.md", { "# A", "text", "more" })
  maps.invalidate()

  local buf = edit_markdown(dir .. "/A.md")
  breadcrumb.render(buf)

  local m = marks(buf)
  T.eq(#m, 1)
  T.eq(m[1][2], 2, "on the last line")
  T.falsy(m[1][4].virt_lines_above)

  cleanup(dir)
end)

T.test("no breadcrumb for a note not in any index", function()
  local dir = tmpdir()
  write(dir, "Loose.md", { "---", "tags: [x]", "---", "# Loose" })
  maps.invalidate()

  local buf = edit_markdown(dir .. "/Loose.md")
  breadcrumb.render(buf)
  T.eq(#marks(buf), 0)

  cleanup(dir)
end)

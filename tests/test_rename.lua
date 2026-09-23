local T = _G.NMTEST
local rename = require("note-manager.rename")

local function tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

local function write(dir, rel, lines)
  local path = dir .. "/" .. rel
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

local function read(dir, rel)
  return table.concat(vim.fn.readfile(dir .. "/" .. rel), "\n")
end

local function cleanup(dir)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

T.test("renames a note and relinks wikilinks", function()
  local dir = tmpdir()
  write(dir, "folder/Old.md", {
    "---",
    "aliases:",
    "  - OldAlias",
    "---",
    "# Old",
    "self [[Old]]",
  })
  write(dir, "A.md", {
    "[[Old]]",
    "[[Old|Display]]",
    "[[Old#Intro]]",
    "[[OldAlias]]",
    "[[folder/Old]]",
    "[[folder/Old#Intro|D]]",
  })

  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/folder/Old.md"))
  T.truthy(rename.rename({ path = dir .. "/folder/Old.md", new_name = "New", root = dir }), "renamed")

  T.eq(vim.fn.filereadable(dir .. "/folder/New.md"), 1, "renamed file exists")
  T.eq(vim.fn.filereadable(dir .. "/folder/Old.md"), 0, "old file gone")

  local a = read(dir, "A.md")
  T.truthy(a:find("[[New]]", 1, true), "name link updated")
  T.truthy(a:find("[[New|Display]]", 1, true), "display preserved")
  T.truthy(a:find("[[New#Intro]]", 1, true), "heading preserved")
  T.truthy(a:find("[[OldAlias]]", 1, true), "alias link untouched")
  T.truthy(a:find("[[folder/New]]", 1, true), "path link updated")
  T.truthy(a:find("[[folder/New#Intro|D]]", 1, true), "path+heading+display")

  T.truthy(read(dir, "folder/New.md"):find("self [[New]]", 1, true), "self-link updated")

  cleanup(dir)
end)

T.test("aborts when the destination exists", function()
  local dir = tmpdir()
  write(dir, "Old.md", { "# Old" })
  write(dir, "New.md", { "# New" })
  write(dir, "A.md", { "[[Old]]" })

  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Old.md"))
  T.falsy(rename.rename({ path = dir .. "/Old.md", new_name = "New", root = dir }), "aborted")

  T.eq(vim.fn.filereadable(dir .. "/Old.md"), 1, "old file kept")
  T.eq(read(dir, "A.md"), "[[Old]]", "links untouched")

  cleanup(dir)
end)

T.test("moves into a subfolder for a path-style new name", function()
  local dir = tmpdir()
  write(dir, "Old.md", { "# Old" })
  write(dir, "A.md", { "[[Old]]" })

  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Old.md"))
  rename.rename({ path = dir .. "/Old.md", new_name = "sub/New", root = dir })

  T.eq(vim.fn.filereadable(dir .. "/sub/New.md"), 1, "moved into sub/")
  T.truthy(read(dir, "A.md"):find("[[New]]", 1, true), "name link updated to the new basename")

  cleanup(dir)
end)

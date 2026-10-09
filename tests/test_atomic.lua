local T = _G.NMTEST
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

T.test("atomic promotes a note (renames to the claim and tags it)", function()
  local dir = tmpdir()
  write(dir, "Raw Idea.md", { "---", "tags: [x]", "---", "# Raw Idea", "some thought" })
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Raw Idea.md"))

  require("note-manager").atomic({ title = "A claim about the idea" })

  T.eq(vim.fn.filereadable(dir .. "/A claim about the idea.md"), 1, "renamed to the claim")
  T.eq(vim.fn.filereadable(dir .. "/Raw Idea.md"), 0, "old name gone")
  T.truthy((fm.get(0, "tags") or ""):find("atomic", 1, true), "tagged atomic")

  cleanup(dir)
end)

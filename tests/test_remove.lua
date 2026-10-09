local T = _G.NMTEST
local remove = require("note-manager.remove")
local cache = require("note-manager.cache")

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

T.test("removes the current note and purges the cache", function()
  local dir = tmpdir()
  write(dir, "A.md", { "---", "tags: [x]", "---", "# A" })
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/A.md"))
  local buf = vim.api.nvim_get_current_buf()

  require("note-manager.sources.files").get({ root = dir })
  T.truthy(cache.load(dir).files["A.md"], "cached before removal")

  T.truthy(remove.remove({ force = true }))

  T.eq(vim.fn.filereadable(dir .. "/A.md"), 0, "file deleted")
  T.falsy(cache.load(dir).files["A.md"], "cache entry dropped")
  T.falsy(vim.api.nvim_buf_is_valid(buf), "buffer wiped")

  cleanup(dir)
end)

T.test("a removed note leaves the review queue", function()
  local dir = tmpdir()
  vim.fn.system({ "git", "-C", dir, "init", "-q" })
  vim.fn.system({ "git", "-C", dir, "config", "user.email", "t@e" })
  vim.fn.system({ "git", "-C", dir, "config", "user.name", "T" })
  write(dir, "A.md", { "---", "tags: [x]", "---", "# A" })
  vim.fn.system({ "git", "-C", dir, "add", "-A" })
  vim.fn.system({ "git", "-C", dir, "commit", "-qm", "init" })

  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/A.md"))
  local review = require("note-manager.review")
  T.truthy(remove.remove({ force = true }))

  local rels = {}
  for _, e in ipairs(review.due_notes(dir, { limit = 0 })) do
    rels[e.rel] = true
  end
  T.falsy(rels["A.md"], "removed note is not due for review")

  cleanup(dir)
end)

local T = _G.NMTEST
local backlinks = require("note-manager.backlinks")

local function write(dir, rel, lines)
  local path = dir .. "/" .. rel
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

local function setup()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  write(dir, "B.md", { "---", "aliases:", "  - Bee", "---", "# B", "", "out [[A]]" })
  write(dir, "A.md", { "see [[B]] here" })
  write(dir, "C.md", { "see [[B|Bee note]] here" })
  write(dir, "D.md", { "see [[Bee]] here" })
  write(dir, "sub/Deep.md", { "see [[B#Heading]] here" })
  write(dir, "E.md", { "the bee flies" })
  write(dir, "F.md", { "see [[Other]] here" })
  write(dir, "G.md", { "```", "[[B]]", "the bee flies", "```" })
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

local function collect(dir)
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/B.md"))
  local entries = backlinks.find(0, { root = dir })
  local map = {}
  for _, e in ipairs(entries) do
    map[e.rel .. ":" .. e.lnum] = e.kind
  end
  return entries, map
end

T.test("finds linked backlinks by name, alias and heading", function()
  local dir = setup()
  local entries, map = collect(dir)

  T.eq(#entries, 5, "four links + one mention")
  T.eq(map["A.md:1"], "link")
  T.eq(map["C.md:1"], "link")
  T.eq(map["D.md:1"], "link")
  T.eq(map["sub/Deep.md:1"], "link")

  T.falsy(map["B.md:7"], "self-links excluded")
  T.falsy(map["F.md:1"], "unrelated notes excluded")

  cleanup(dir)
end)

T.test("finds unlinked mentions and skips code fences", function()
  local dir = setup()
  local _, map = collect(dir)

  T.eq(map["E.md:1"], "mention")
  T.falsy(map["G.md:2"], "link inside a fence excluded")
  T.falsy(map["G.md:3"], "mention inside a fence excluded")

  cleanup(dir)
end)

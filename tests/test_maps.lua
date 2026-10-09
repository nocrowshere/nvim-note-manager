local T = _G.NMTEST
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

T.test("derives parent indexes from index links", function()
  local dir = tmpdir()
  write(dir, "Index.md", { "---", "tags:", "  - index", "---", "# Index", "[[A]]", "[[B]]" })
  write(dir, "A.md", { "# A" })
  write(dir, "B.md", { "# B" })
  write(dir, "Loose.md", { "# Loose" })
  maps.invalidate()

  T.eq(maps.parents(dir, "A.md"), { "Index.md" })
  T.eq(maps.parents(dir, "B.md"), { "Index.md" })
  T.eq(maps.parents(dir, "Loose.md"), {}, "notes not in an index have no parents")

  cleanup(dir)
end)

T.test("shows every parent when several indexes link a note", function()
  local dir = tmpdir()
  write(dir, "I1.md", { "---", "tags: [index]", "---", "[[A]]" })
  write(dir, "I2.md", { "---", "tags: [index]", "---", "[[A]]" })
  write(dir, "A.md", { "# A" })
  maps.invalidate()

  T.eq(maps.parents(dir, "A.md"), { "I1.md", "I2.md" })

  cleanup(dir)
end)

T.test("index_exclude_tag opts a note out of being an index", function()
  local dir = tmpdir()
  write(dir, "Index.md", { "---", "tags: [index, no-index]", "---", "[[A]]" })
  write(dir, "A.md", { "# A" })
  maps.invalidate()

  T.eq(maps.parents(dir, "A.md"), {}, "excluded index creates no parents")

  cleanup(dir)
end)

T.test("references never parent, and normal hubs skip references", function()
  local dir = tmpdir()
  write(dir, "Hub.md", { "---", "tags: [index]", "---", "[[Plain]]", "[[Ref]]" })
  write(dir, "Ref.md", { "---", "tags: [reference]", "---", "[[Derived]]" })
  write(dir, "Plain.md", { "# Plain" })
  write(dir, "Derived.md", { "# Derived" })
  maps.invalidate()

  T.eq(maps.parents(dir, "Plain.md"), { "Hub.md" })
  T.eq(maps.parents(dir, "Ref.md"), {}, "a normal hub does not parent a reference")
  T.eq(maps.parents(dir, "Derived.md"), {}, "a reference is not a hub")

  cleanup(dir)
end)

T.test("reference collections parent references", function()
  local dir = tmpdir()
  write(dir, "Coll.md", { "---", "tags: [index, reference]", "---", "[[Ref]]", "[[Plain]]" })
  write(dir, "Ref.md", { "---", "tags: [reference]", "---", "# Ref" })
  write(dir, "Plain.md", { "# Plain" })
  maps.invalidate()

  T.eq(maps.parents(dir, "Ref.md"), { "Coll.md" })
  T.eq(maps.parents(dir, "Plain.md"), {}, "a reference collection does not parent non-references")

  cleanup(dir)
end)

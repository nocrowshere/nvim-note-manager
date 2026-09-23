local T = _G.NMTEST
local cache = require("note-manager.cache")

local function tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

T.test("cache saves and loads entries", function()
  local dir = tmpdir()
  local data = {
    version = 1,
    head = "abc",
    files = {
      ["a.md"] = {
        mtime = 1,
        size = 2,
        hash = "h",
        aliases = { "X" },
        tags = { "y" },
        links = { { lm = 1, f = "Z" } },
      },
    },
  }
  T.truthy(cache.save(dir, data), "saved")
  local loaded = cache.load(dir)
  T.truthy(loaded, "loaded")
  T.eq(loaded.files["a.md"].aliases, { "X" })
  T.eq(loaded.files["a.md"].tags, { "y" })
  T.eq(loaded.files["a.md"].links[1].f, "Z")
  vim.fn.delete(dir, "rf")
end)

T.test("cache ignores a mismatched version", function()
  local dir = tmpdir()
  vim.fn.mkdir(dir .. "/.note-manager", "p")
  local f = io.open(cache.path(dir), "wb")
  f:write(vim.mpack.encode({ version = 999, files = {} }))
  f:close()
  T.falsy(cache.load(dir))
  vim.fn.delete(dir, "rf")
end)

T.test("sync invalidates entries when the file changes", function()
  local dir = tmpdir()
  local path = dir .. "/A.md"
  vim.fn.writefile({ "# A" }, path)
  local files = { { rel = "A.md", path = path } }

  local data, dirty = cache.sync(dir, files)
  T.truthy(dirty and data.files["A.md"], "new entry")
  data.files["A.md"].aliases = { "Keep" }
  cache.save(dir, data)

  -- Unchanged: the entry (and derived data) is preserved.
  local data2, dirty2 = cache.sync(dir, files)
  T.eq(data2.files["A.md"].aliases, { "Keep" })
  T.falsy(dirty2, "no change")

  -- Changed, same byte length but newer mtime.
  vim.fn.writefile({ "# B" }, path)
  local t = os.time() + 5
  vim.uv.fs_utime(path, t, t)
  local data3, dirty3 = cache.sync(dir, files)
  T.truthy(dirty3, "dirty after change")
  T.falsy(data3.files["A.md"].aliases, "derived data cleared")

  vim.fn.delete(dir, "rf")
end)

T.test("sync invalidates a committed change via git", function()
  local dir = tmpdir()
  local function sh(cmd)
    vim.system({ "bash", "-lc", cmd }, { cwd = dir, text = true }):wait()
  end
  sh("git init -q && git config user.email t@e.com && git config user.name T && git config commit.gpgsign false")

  local path = dir .. "/A.md"
  vim.fn.writefile({ "# A" }, path)
  sh("git add A.md && git commit -q -m init")

  local files = { { rel = "A.md", path = path } }
  local data = cache.sync(dir, files)
  data.files["A.md"].aliases = { "Keep" }
  cache.save(dir, data)

  -- Commit a change (clean worktree): the index blob hash must catch it.
  vim.fn.writefile({ "# B" }, path)
  sh("git add A.md && git commit -q -m change")

  local data2, dirty = cache.sync(dir, files)
  T.truthy(dirty, "committed change detected via git")
  T.falsy(data2.files["A.md"].aliases, "derived data cleared")

  vim.fn.delete(dir, "rf")
end)

T.test("ensure_gitignore adds the cache dir once", function()
  local dir = tmpdir()
  vim.fn.mkdir(dir .. "/.git", "p")
  cache.ensure_gitignore(dir)
  cache.ensure_gitignore(dir)
  local lines = vim.fn.readfile(dir .. "/.gitignore")
  local count = 0
  for _, line in ipairs(lines) do
    if vim.trim(line) == ".note-manager/" then
      count = count + 1
    end
  end
  T.eq(count, 1, "added exactly once")
  vim.fn.delete(dir, "rf")
end)

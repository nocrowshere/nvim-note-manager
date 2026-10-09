local T = _G.NMTEST
local git = require("note-manager.git")

local this = debug.getinfo(1, "S").source:sub(2)
local testdir = vim.fn.fnamemodify(this, ":h")
local root = vim.fn.fnamemodify(testdir, ":h")
local repo = root .. "/.tmp-tests/repo"

local function sh(cmd)
  local res = vim.system({ "bash", "-lc", cmd }, { cwd = repo, text = true }):wait()
  if res.code ~= 0 then
    error(("command failed: %s\n%s"):format(cmd, res.stderr))
  end
  return res.stdout
end

local function write(rel, content)
  local path = repo .. "/" .. rel
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(vim.split(content, "\n"), path)
end

local function setup()
  vim.fn.delete(repo, "rf")
  vim.fn.mkdir(repo, "p")
  sh("git init -q")
  sh("git config user.email test@example.com")
  sh("git config user.name Test")
  sh("git config commit.gpgsign false")
  write(".gitignore", "ignored.md")
  write("tracked.md", "# tracked")
  write("uncommitted.md", "# uncommitted")
  write("sub/nested.md", "# nested")
  sh("git add .gitignore tracked.md uncommitted.md sub/nested.md")
  sh("git commit -q -m init")
  -- Work that is not committed yet:
  write("uncommitted.md", "# uncommitted modified")
  write("untracked.md", "# untracked")
  write("ignored.md", "# ignored")
  write("notes.txt", "not markdown")
  write(".obsidian/config.md", "# excluded")
end

T.test("detects the repository root", function()
  setup()
  T.eq(git.root(repo), repo)
end)

T.test("returns nil outside a repository", function()
  -- Use a location outside any repo (the project itself may be one).
  local outside = vim.fn.tempname()
  vim.fn.mkdir(outside, "p")
  local detected = git.root(outside)
  vim.fn.delete(outside, "rf")
  T.falsy(detected)
end)

T.test("lists tracked, modified and untracked markdown files", function()
  setup()
  local files = git.files({ root = repo, exclude = { "%.obsidian/" } })
  local rels = {}
  for _, f in ipairs(files) do
    rels[#rels + 1] = f.rel
  end
  table.sort(rels)
  T.eq(rels, {
    "sub/nested.md",
    "tracked.md",
    "uncommitted.md",
    "untracked.md",
  })
end)

T.test("reports git index hashes, status and grep hits", function()
  setup()

  local index = git.index_hashes(repo)
  T.truthy(index["tracked.md"], "tracked file hashed")
  T.truthy(index["sub/nested.md"], "nested tracked file hashed")
  T.falsy(index["untracked.md"], "untracked not in the index")

  local modified, untracked = git.status(repo)
  T.truthy(modified["uncommitted.md"], "worktree modification detected")
  T.truthy(untracked["untracked.md"], "untracked file detected")

  T.truthy(git.head(repo), "HEAD commit hash")

  local hits = git.grep_files(repo, { "tracked" })
  T.truthy(hits, "a search tool is available")
  local found = false
  for _, rel in ipairs(hits) do
    if rel == "tracked.md" then
      found = true
    end
  end
  T.truthy(found, "grep found tracked.md")
end)

T.test("excludes tracked files deleted from the working tree", function()
  setup()
  vim.fn.delete(repo .. "/tracked.md")
  local rels = {}
  for _, f in ipairs(git.files({ root = repo, exclude = { "%.obsidian/" } })) do
    rels[f.rel] = true
  end
  T.falsy(rels["tracked.md"], "deleted-but-tracked file is not listed")
  T.truthy(rels["uncommitted.md"], "other files still listed")
end)

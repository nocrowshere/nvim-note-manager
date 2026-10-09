-- Git-aware file discovery.
--
-- Uses `git ls-files` so that tracked files AND uncommitted/untracked files
-- are included, while still honouring .gitignore. Falls back to a plain
-- recursive scan when the project is not a git repository.
local M = {}

local function split_nul(s)
  local out = {}
  for part in vim.gsplit(s, "\0", { plain = true }) do
    if part ~= "" then
      out[#out + 1] = part
    end
  end
  return out
end

---Run a command and return stdout, or nil plus an error message.
local function run(cmd, cwd)
  local ok, res = pcall(vim.system, cmd, { cwd = cwd, text = true })
  if not ok or not res then
    return nil, "failed to run: " .. table.concat(cmd, " ")
  end
  local out = res:wait()
  if out.code ~= 0 then
    return nil, (out.stderr ~= "" and out.stderr) or ("exit code " .. out.code)
  end
  return out.stdout or ""
end

---Detect the git project root. Returns nil outside a repository.
---@param cwd string|nil
---@return string|nil
function M.root(cwd)
  cwd = cwd or vim.fn.getcwd()
  local out = run({ "git", "rev-parse", "--show-toplevel" }, cwd)
  if not out then
    return nil
  end
  local root = vim.trim(out)
  if root == "" then
    return nil
  end
  return root
end

---Run a command, returning stdout when the exit code is one of `ok_codes`.
local function run_ok(cmd, cwd, ok_codes)
  local ok, res = pcall(vim.system, cmd, { cwd = cwd, text = true })
  if not ok or not res then
    return nil
  end
  local out = res:wait()
  for _, code in ipairs(ok_codes) do
    if out.code == code then
      return out.stdout or ""
    end
  end
  return nil
end

---HEAD commit hash, or nil (no commits / not a repo).
---@param root string
---@return string|nil
function M.head(root)
  local out = run({ "git", "rev-parse", "HEAD" }, root)
  if not out then
    return nil
  end
  local h = vim.trim(out)
  return h ~= "" and h or nil
end

---Map of vault-relative path -> index blob hash (tracked files).
---@param root string
---@return table<string,string>
function M.index_hashes(root)
  local out = run({ "git", "ls-files", "-s", "-z" }, root)
  local map = {}
  if not out then
    return map
  end
  for _, entry in ipairs(split_nul(out)) do
    local hash, path = entry:match("^%d+ (%x+) %d+\t(.*)$")
    if hash and path then
      map[path] = hash
    end
  end
  return map
end

---Tracked files with worktree/index changes, and untracked (non-ignored) files.
---@param root string
---@return table modified, table untracked
function M.status(root)
  local out = run({ "git", "status", "--porcelain", "-z" }, root)
  local modified, untracked = {}, {}
  if not out then
    return modified, untracked
  end
  local parts = split_nul(out)
  local i = 1
  while i <= #parts do
    local entry = parts[i]
    local xy = entry:sub(1, 2)
    local path = entry:sub(4)
    if xy == "??" then
      untracked[path] = true
    else
      modified[path] = true
      if xy:sub(1, 1) == "R" or xy:sub(1, 1) == "C" then
        i = i + 1 -- skip the original path of a rename/copy
      end
    end
    i = i + 1
  end
  return modified, untracked
end

---Vault-relative files containing any of `names`, via ripgrep or git grep.
---Returns nil when no search tool is usable (caller should fall back).
---@param root string
---@param names string[]
---@return string[]|nil
function M.grep_files(root, names)
  if not names or #names == 0 then
    return {}
  end

  if vim.fn.executable("rg") == 1 then
    local cmd = { "rg", "--files-with-matches", "--ignore-case", "--fixed-strings", "--glob", "*.md" }
    for _, name in ipairs(names) do
      cmd[#cmd + 1] = "-e"
      cmd[#cmd + 1] = name
    end
    local out = run_ok(cmd, root, { 0, 1 })
    if out then
      local result = {}
      for _, line in ipairs(vim.split(out, "\n", { plain = true })) do
        local rel = line:gsub("^%./", "")
        if rel ~= "" then
          result[#result + 1] = rel
        end
      end
      return result
    end
  end

  if vim.fn.executable("git") == 1 and M.root(root) then
    local cmd = { "git", "grep", "-l", "-i", "-F", "--untracked", "--exclude-standard" }
    for _, name in ipairs(names) do
      cmd[#cmd + 1] = "-e"
      cmd[#cmd + 1] = name
    end
    local out = run_ok(cmd, root, { 0, 1 })
    if out then
      local result = {}
      for _, line in ipairs(vim.split(out, "\n", { plain = true })) do
        local rel = line:gsub("^%./", "")
        if rel ~= "" then
          result[#result + 1] = rel
        end
      end
      return result
    end
  end

  return nil
end

local function base_name(path)
  return path:match("([^/]+)$") or path
end

local function has_extension(path, extensions)
  local ext = base_name(path):match("%.([^.]+)$")
  if not ext then
    return false
  end
  ext = ext:lower()
  for _, e in ipairs(extensions) do
    if ext == e:lower() then
      return true
    end
  end
  return false
end

local function is_excluded(rel, patterns)
  for _, pat in ipairs(patterns) do
    if rel:find(pat) then
      return true
    end
  end
  return false
end

---List markdown files in a git project.
---
---Returns `files, root` where each file is `{ rel = <path relative to root>,
---path = <absolute path> }`.
---@param opts table|nil
---@return table[] files
---@return string root
function M.files(opts)
  opts = opts or {}
  local root = opts.root or M.root(opts.cwd) or vim.fn.getcwd()
  local extensions = opts.extensions or { "md", "markdown" }
  local exclude = opts.exclude or {}
  local files, seen = {}, {}

  local function add(rel)
    if rel == "" then
      return
    end
    rel = rel:gsub("^%./", "")
    if seen[rel] then
      return
    end
    seen[rel] = true
    if not has_extension(rel, extensions) then
      return
    end
    if is_excluded(rel, exclude) then
      return
    end
    local path = root .. "/" .. rel
    if vim.fn.filereadable(path) == 0 then
      -- Tracked in the index but gone from the working tree (unstaged delete
      -- or rename): never list a file that does not exist.
      return
    end
    files[#files + 1] = { rel = rel, path = path }
  end

  local stdout = run({
    "git",
    "ls-files",
    "-z",
    "--cached",
    "--others",
    "--exclude-standard",
  }, root)

  if stdout then
    for _, rel in ipairs(split_nul(stdout)) do
      add(rel)
    end
    if opts.include_ignored then
      local ignored = run({
        "git",
        "ls-files",
        "-z",
        "--others",
        "--ignored",
        "--exclude-standard",
      }, root)
      if ignored then
        for _, rel in ipairs(split_nul(ignored)) do
          add(rel)
        end
      end
    end
  else
    -- Not a git repository: plain recursive scan.
    local found = vim.fs.find(function(name)
      return has_extension(name, extensions)
    end, { path = root, type = "file", limit = math.huge })
    for _, abs in ipairs(found) do
      local rel = abs:sub(#root + 2)
      add(rel)
    end
  end

  table.sort(files, function(a, b)
    return a.rel < b.rel
  end)
  return files, root
end

return M

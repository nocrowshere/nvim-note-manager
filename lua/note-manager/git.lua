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
    files[#files + 1] = { rel = rel, path = root .. "/" .. rel }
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

-- Vault index used to resolve [[wikilinks]] to files.
local M = {}

local function stem(path)
  return (path:gsub("%.[^%.]+$", ""))
end

---Build an index from source items (see sources/files.lua).
---@param items table[]
---@return table
function M.build(items)
  local idx = {
    by_basename = {},
    by_rel = {}, -- rel path without extension -> path
    by_rel_ext = {}, -- rel path with extension -> path
    by_alias = {},
    items = items,
  }
  local function push(t, key, value)
    local list = t[key]
    if not list then
      list = {}
      t[key] = list
    end
    list[#list + 1] = value
  end

  for _, item in ipairs(items) do
    local path = item.data.path
    local rel = item.data.rel
    local base = rel:match("([^/]+)$") or rel
    push(idx.by_basename, stem(base):lower(), path)
    idx.by_rel[stem(rel):lower()] = path
    idx.by_rel_ext[rel:lower()] = path
    for _, alias in ipairs(item.data.aliases or {}) do
      push(idx.by_alias, alias:lower(), path)
    end
  end
  return idx
end

---Resolve a link target to candidate paths, most specific first.
---@param idx table
---@param target string
---@param current_dir string|nil vault-relative dir of the current note ("" = root)
---@return string[] candidates
function M.resolve(idx, target, current_dir)
  local out, seen = {}, {}
  local function add(path)
    if path and not seen[path] then
      seen[path] = true
      out[#out + 1] = path
    end
  end

  local t = (target or ""):gsub("^%./", ""):lower()
  if t == "" then
    return out
  end
  local has_slash = t:find("/", 1, true) ~= nil

  -- Exact vault-relative path (with and without extension).
  add(idx.by_rel_ext[t])
  add(idx.by_rel[t])

  -- Same directory as the current note.
  if current_dir ~= nil then
    local prefix = current_dir == "" and "" or (current_dir .. "/")
    add(idx.by_rel_ext[prefix .. t])
    add(idx.by_rel[prefix .. t])
  end

  -- A confident path match (target contains a folder) should not also pull in
  -- every file that shares the basename.
  if not (#out > 0 and has_slash) then
    local base = t:match("([^/]+)$") or t
    for _, path in ipairs(idx.by_basename[stem(base):lower()] or {}) do
      add(path)
    end
    for _, path in ipairs(idx.by_alias[t] or {}) do
      add(path)
    end
  end

  return out
end

return M

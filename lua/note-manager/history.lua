-- Frecency history: recently viewed/edited notes with time decay.
--
-- Each note keeps an exponentially-decayed score. Every event multiplies the
-- score by exp(-elapsed/halflife) and adds a weight (views and edits differ),
-- so frequent/recent notes rise and stale ones fade. Persisted per vault in
-- `.note-manager/history.mpack`.
local M = {}

local VERSION = 1
local stores = {} -- root -> data
local dirty = {} -- root -> bool

local function config()
  return require("note-manager.config").get()
end

local function file_path(root)
  return config().history_file or (root .. "/.note-manager/history.mpack")
end

local function halflife_seconds()
  return math.max(1, (config().history_halflife_days or 7) * 86400)
end

---Current time (seconds). Overridable in tests.
function M.now()
  return os.time()
end

---Load the history store for a root (cached).
---@param root string
---@return table
function M.load(root)
  if stores[root] then
    return stores[root]
  end
  local data = { version = VERSION, files = {} }
  local f = io.open(file_path(root), "rb")
  if f then
    local blob = f:read("*a")
    f:close()
    if blob and blob ~= "" then
      local ok, decoded = pcall(vim.mpack.decode, blob)
      if ok and type(decoded) == "table" and decoded.version == VERSION and type(decoded.files) == "table" then
        data = decoded
      end
    end
  end
  stores[root] = data
  return data
end

---Persist the history store when it has changed.
---@param root string
---@return boolean
function M.save(root)
  if not dirty[root] then
    return true
  end
  local data = M.load(root)
  local path = file_path(root)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local ok, blob = pcall(vim.mpack.encode, data)
  if not ok then
    return false
  end
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "wb")
  if not f then
    return false
  end
  f:write(blob)
  f:close()
  if os.rename(tmp, path) then
    dirty[root] = false
    require("note-manager.cache").ensure_gitignore(root)
    return true
  end
  return false
end

---Save every dirty store (called on leave/exit).
function M.save_all()
  for root in pairs(dirty) do
    M.save(root)
  end
end

---Decayed score of an entry at time `now` (halves every `history_halflife_days`).
local function decayed(entry, now)
  local dt = now - (entry.last or now)
  if dt < 0 then
    dt = 0
  end
  return (entry.score or 0) * (2 ^ (-dt / halflife_seconds()))
end

local function evict(data, now)
  local max = config().history_max_entries or 1000
  local count = 0
  for _ in pairs(data.files) do
    count = count + 1
  end
  if count <= max then
    return
  end
  local entries = {}
  for rel, entry in pairs(data.files) do
    entries[#entries + 1] = { rel = rel, score = decayed(entry, now) }
  end
  table.sort(entries, function(a, b)
    return a.score < b.score
  end)
  for i = 1, count - max do
    data.files[entries[i].rel] = nil
  end
end

---Record a view/edit for a note.
---@param root string
---@param rel string vault-relative path
---@param kind "view"|"edit"
---@param now integer|nil
function M.record(root, rel, kind, now)
  if not config().history then
    return
  end
  now = now or M.now()
  local data = M.load(root)
  local entry = data.files[rel]
  if not entry then
    entry = { score = 0, last = now, views = 0, edits = 0 }
    data.files[rel] = entry
  end
  local weight = kind == "edit" and (config().history_edit_weight or 2) or (config().history_view_weight or 1)
  entry.score = decayed(entry, now) + weight
  entry.last = now
  if kind == "edit" then
    entry.edits = (entry.edits or 0) + 1
  else
    entry.views = (entry.views or 0) + 1
  end
  dirty[root] = true
  evict(data, now)
end

---Ranked history entries for a root (score descending).
---@param root string
---@param opts table|nil { limit, now }
---@return table[]
function M.list(root, opts)
  opts = opts or {}
  local now = opts.now or M.now()
  local out = {}
  for rel, entry in pairs(M.load(root).files) do
    out[#out + 1] = {
      rel = rel,
      path = root .. "/" .. rel,
      score = decayed(entry, now),
      last = entry.last or 0,
      views = entry.views or 0,
      edits = entry.edits or 0,
    }
  end
  table.sort(out, function(a, b)
    if a.score ~= b.score then
      return a.score > b.score
    end
    if a.last ~= b.last then
      return a.last > b.last
    end
    return a.rel < b.rel
  end)
  local limit = opts.limit or config().recent_limit or 50
  if limit and limit > 0 and #out > limit then
    local trimmed = {}
    for i = 1, limit do
      trimmed[i] = out[i]
    end
    out = trimmed
  end
  return out
end

---Move a note's history to a new path (used by :NoteRename).
---@param root string
---@param old_rel string
---@param new_rel string
function M.rename(root, old_rel, new_rel)
  local data = M.load(root)
  local entry = data.files[old_rel]
  if entry then
    data.files[old_rel] = nil
    data.files[new_rel] = entry
    dirty[root] = true
  end
end

---Forget a vault's history.
---@param root string
function M.clear(root)
  stores[root] = { version = VERSION, files = {} }
  dirty[root] = true
  M.save(root)
end

---Drop a single note from the history.
---@param root string
---@param rel string
function M.forget(root, rel)
  local data = M.load(root)
  if data.files[rel] then
    data.files[rel] = nil
    dirty[root] = true
    M.save(root)
  end
end

---Root + vault-relative path for a buffer, when it is a trackable note.
---@param bufnr integer|nil
---@return string|nil root
---@return string|nil rel
function M.locate(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" or vim.bo[bufnr].buftype ~= "" or not vim.bo[bufnr].buflisted then
    return nil
  end
  local ext = path:match("%.([^.]+)$")
  local ok_ext = false
  for _, e in ipairs(config().extensions or { "md" }) do
    if ext and ext:lower() == e:lower() then
      ok_ext = true
      break
    end
  end
  if not ok_ext then
    return nil
  end
  local dir = vim.fn.fnamemodify(path, ":h")
  local root = require("note-manager.git").root(dir) or dir
  local prefix = root .. "/"
  if path:sub(1, #prefix) ~= prefix then
    return nil
  end
  return root, path:sub(#prefix + 1)
end

---Root for a buffer (vault root, else its directory).
---@param bufnr integer|nil
---@return string
function M.root_for(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  local dir = path ~= "" and vim.fn.fnamemodify(path, ":h") or vim.fn.getcwd()
  return require("note-manager.git").root(dir) or dir
end

---Record the current buffer as viewed.
function M.record_view(bufnr)
  local root, rel = M.locate(bufnr)
  if root then
    M.record(root, rel, "view")
  end
end

---Record the current buffer as edited (saved).
function M.record_edit(bufnr)
  local root, rel = M.locate(bufnr)
  if root then
    M.record(root, rel, "edit")
  end
end

local augroup

---Install autocmds. Safe to call multiple times.
function M.setup()
  if augroup then
    return
  end
  augroup = vim.api.nvim_create_augroup("NoteManagerHistory", { clear = true })

  vim.api.nvim_create_autocmd("BufEnter", {
    group = augroup,
    callback = function(args)
      if config().history and vim.bo[args.buf].filetype == "markdown" then
        M.record_view(args.buf)
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = augroup,
    callback = function(args)
      if config().history and vim.bo[args.buf].filetype == "markdown" then
        M.record_edit(args.buf)
        M.save(M.root_for(args.buf))
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, {
    group = augroup,
    callback = function()
      M.save_all()
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = augroup,
    callback = function()
      M.save_all()
    end,
  })
end

return M

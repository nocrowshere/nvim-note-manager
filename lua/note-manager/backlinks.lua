-- Backlinks: notes that reference the current note, either with a [[wikilink]]
-- or as an unlinked mention of its name/alias.
--
-- Link data comes from the vault cache (git-invalidated); unlinked mentions are
-- narrowed with ripgrep/git grep and only the candidate files are read.
local links_mod = require("note-manager.links")
local ts = require("note-manager.ts")

local M = {}

local function stem(path)
  return (path:gsub("%.[^%.]+$", ""))
end

local function basename(path)
  return path:match("([^/]+)$") or path
end

---Names by which a note can be referenced (path variants + aliases).
local function note_names(rel, aliases)
  local names = {}
  local function add(n)
    if n and n ~= "" then
      names[#names + 1] = n
    end
  end
  add(stem(rel))
  add(stem(basename(rel)))
  add(basename(rel))
  for _, a in ipairs(aliases or {}) do
    add(a)
  end
  return names
end

---0-based positions of whole-phrase, case-insensitive `names` in `line`,
---excluding anything inside the link `spans` (1-based inclusive ranges).
local function find_mentions(line, names, spans)
  local lower = line:lower()
  local found = {}
  local function in_span(pos)
    for _, sp in ipairs(spans) do
      if pos >= sp.s and pos <= sp.e then
        return true
      end
    end
    return false
  end

  for _, name in ipairs(names) do
    local needle = name:lower()
    if #needle > 0 then
      local init = 1
      while true do
        local s, e = lower:find(needle, init, true)
        if not s then
          break
        end
        local before = s > 1 and lower:sub(s - 1, s - 1) or ""
        local after = e < #lower and lower:sub(e + 1, e + 1) or ""
        local boundary = not before:match("[%w_]") and not after:match("[%w_]")
        if boundary and not in_span(s) then
          found[#found + 1] = s - 1 -- 0-based
        end
        init = e + 1
      end
    end
  end
  return found
end

local function point_in(r, row, col)
  if row < r.sr or row > r.er then
    return false
  end
  if row == r.sr and col < r.sc then
    return false
  end
  if row == r.er and col >= r.ec then
    return false
  end
  return true
end

local function point_in_any(ranges, row, col)
  for _, r in ipairs(ranges or {}) do
    if point_in(r, row, col) then
      return true
    end
  end
  return false
end

---Collect code-filtered wikilink targets for one file: { {lm, f, d}, ... }.
local function scan_links(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then
    return {}
  end

  local code = {}
  local data = ts.collect_string(table.concat(lines, "\n"))
  if data then
    code = data.code
  end

  local out = {}
  for i, line in ipairs(lines) do
    if line:find("[[", 1, true) then
      for _, link in ipairs(links_mod.links_in_line(line)) do
        if not point_in_any(code, i - 1, link.start_col) then
          out[#out + 1] = { lm = i, f = link.file, d = link.display }
        end
      end
    end
  end
  return out
end

M.scan_links = scan_links

---Find backlinks/mentions for the buffer's note.
---@param bufnr integer|nil
---@param opts table|nil { root }
---@return table[] entries (path, rel, lnum, text, kind, count, link_count)
---@return string root
function M.find(bufnr, opts)
  opts = opts or {}
  bufnr = bufnr or vim.api.nvim_get_current_buf()

  local index = require("note-manager.index")
  local cache = require("note-manager.cache")
  local git = require("note-manager.git")

  local ctx = links_mod.context(bufnr, opts.root)
  local current_path = ctx.path
  if current_path == "" then
    return {}, ctx.root
  end

  local current_rel
  if current_path:sub(1, #ctx.root + 1) == ctx.root .. "/" then
    current_rel = current_path:sub(#ctx.root + 2)
  else
    current_rel = basename(current_path)
  end

  local aliases = {}
  for _, item in ipairs(ctx.items) do
    if item.data.path == current_path then
      aliases = item.data.aliases or {}
      break
    end
  end
  local names = note_names(current_rel, aliases)

  local files = {}
  for _, item in ipairs(ctx.items) do
    files[#files + 1] = { rel = item.data.rel, path = item.data.path }
  end

  -- Sync the cache and make sure link data is present.
  local data, dirty = cache.sync(ctx.root, files)
  for _, f in ipairs(files) do
    local entry = data.files[f.rel]
    if entry and entry.links == nil then
      entry.links = scan_links(f.path)
      dirty = true
    end
  end
  if dirty then
    cache.save(ctx.root, data)
  end

  local files_by_rel = {}
  for _, f in ipairs(files) do
    files_by_rel[f.rel] = f
  end

  local lines_cache = {}
  local function read_lines(path)
    if lines_cache[path] == nil then
      local ok, lines = pcall(vim.fn.readfile, path)
      lines_cache[path] = ok and lines or false
    end
    return lines_cache[path] or nil
  end

  local refs_by_file = {}
  local function add_ref(f, lnum, kind, text)
    local group = refs_by_file[f.path]
    if not group then
      group = { path = f.path, rel = f.rel, refs = {} }
      refs_by_file[f.path] = group
    end
    group.refs[#group.refs + 1] = { lnum = lnum, kind = kind, text = text }
  end

  -- Real links come from the cache.
  for _, f in ipairs(files) do
    if f.path ~= current_path then
      local entry = data.files[f.rel]
      local dir = f.rel:match("^(.*)/[^/]*$") or ""
      for _, link in ipairs(entry.links or {}) do
        local matched = false
        for _, candidate in ipairs(index.resolve(ctx.index, link.f, dir)) do
          if candidate == current_path then
            matched = true
            break
          end
        end
        if matched then
          local lines = read_lines(f.path)
          add_ref(f, link.lm, "link", lines and lines[link.lm] or "")
        end
      end
    end
  end

  -- Unlinked mentions: only scan files that contain one of the names.
  local function scan_mentions(f)
    local lines = read_lines(f.path)
    if not lines then
      return
    end

    local code = {}
    local tdata = ts.collect_string(table.concat(lines, "\n"))
    if tdata then
      code = tdata.code
    end

    for i, line in ipairs(lines) do
      local spans = {}
      if line:find("[[", 1, true) then
        for _, link in ipairs(links_mod.links_in_line(line)) do
          spans[#spans + 1] = { s = link.start_col + 1, e = link.end_col }
        end
      end
      for _, pos in ipairs(find_mentions(line, names, spans)) do
        if not point_in_any(code, i - 1, pos) then
          add_ref(f, i, "mention", line)
          break
        end
      end
    end
  end

  local candidates = git.grep_files(ctx.root, names)
  if candidates then
    local wanted = {}
    for _, rel in ipairs(candidates) do
      wanted[rel] = true
    end
    for _, f in ipairs(files) do
      if f.path ~= current_path and wanted[f.rel] then
        scan_mentions(f)
      end
    end
  else
    for _, f in ipairs(files) do
      if f.path ~= current_path then
        scan_mentions(f)
      end
    end
  end

  -- One entry per source file, preferring a real link as the representative.
  local grouped = {}
  for _, group in pairs(refs_by_file) do
    table.sort(group.refs, function(a, b)
      if a.kind ~= b.kind then
        return a.kind == "link"
      end
      return a.lnum < b.lnum
    end)

    local rep = group.refs[1]
    local texts, link_count = {}, 0
    for _, ref in ipairs(group.refs) do
      texts[#texts + 1] = ref.text
      if ref.kind == "link" then
        link_count = link_count + 1
      end
    end

    grouped[#grouped + 1] = {
      path = group.path,
      rel = group.rel,
      lnum = rep.lnum,
      text = rep.text,
      kind = rep.kind,
      count = #group.refs,
      link_count = link_count,
      search = group.rel .. " " .. table.concat(texts, " "),
    }
  end

  -- Real links take priority over mentions.
  table.sort(grouped, function(a, b)
    if a.kind ~= b.kind then
      return a.kind == "link"
    end
    if a.rel ~= b.rel then
      return a.rel < b.rel
    end
    return a.lnum < b.lnum
  end)
  return grouped, ctx.root
end

return M

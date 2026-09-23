-- Backlinks: notes that reference the current note, either with a [[wikilink]]
-- or as an unlinked mention of its name/alias.
--
-- File contents are cached (keyed by path + mtime + size) and code spans/blocks
-- are detected with treesitter so links/mentions inside code are skipped.
local links_mod = require("note-manager.links")
local ts = require("note-manager.ts")

local M = {}

-- path -> { mtime, size, lines, links, code }
local cache = {}

---Drop the parse cache.
function M.clear()
  cache = {}
end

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
  add(rel)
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

---Load (and cache) a file's lines, wikilink targets and code ranges.
local function load(path)
  local mtime = vim.fn.getftime(path)
  local size = vim.fn.getfsize(path)
  if not mtime or mtime < 0 then
    return nil
  end

  local cached = cache[path]
  if cached and cached.mtime == mtime and cached.size == size then
    return cached
  end

  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then
    return nil
  end

  local link_list = {}
  for i, line in ipairs(lines) do
    if line:find("[[", 1, true) then
      for _, link in ipairs(links_mod.links_in_line(line)) do
        link_list[#link_list + 1] = {
          lnum = i,
          file = link.file,
          start = link.start_col,
          end_col = link.end_col,
        }
      end
    end
  end

  local code = {}
  local data = ts.collect_string(table.concat(lines, "\n"))
  if data then
    code = data.code
  end

  cached = { mtime = mtime, size = size, lines = lines, links = link_list, code = code }
  cache[path] = cached
  return cached
end

---Find backlinks/mentions for the buffer's note.
---@param bufnr integer|nil
---@param opts table|nil { root }
---@return table[] entries (path, rel, lnum, text, kind)
---@return string root
function M.find(bufnr, opts)
  opts = opts or {}
  bufnr = bufnr or vim.api.nvim_get_current_buf()

  local index = require("note-manager.index")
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

  local refs_by_file = {}
  for _, item in ipairs(ctx.items) do
    if item.data.path ~= current_path then
      local data = load(item.data.path)
      if data then
        local dir = item.data.rel:match("^(.*)/[^/]*$") or ""
        local kinds = {}

        -- Real links first.
        for _, link in ipairs(data.links) do
          if not point_in_any(data.code, link.lnum - 1, link.start) then
            local candidates = index.resolve(ctx.index, link.file, dir)
            for _, candidate in ipairs(candidates) do
              if candidate == current_path then
                kinds[link.lnum] = "link"
                break
              end
            end
          end
        end

        -- Unlinked mentions (only on lines without a matching link).
        if #names > 0 then
          for i, line in ipairs(data.lines) do
            if not kinds[i] then
              local spans = {}
              for _, link in ipairs(data.links) do
                if link.lnum == i then
                  spans[#spans + 1] = { s = link.start + 1, e = link.end_col }
                end
              end
              for _, pos in ipairs(find_mentions(line, names, spans)) do
                if not point_in_any(data.code, i - 1, pos) then
                  kinds[i] = "mention"
                  break
                end
              end
            end
          end
        end

        for lnum, kind in pairs(kinds) do
          local group = refs_by_file[item.data.path]
          if not group then
            group = { path = item.data.path, rel = item.data.rel, refs = {} }
            refs_by_file[item.data.path] = group
          end
          group.refs[#group.refs + 1] = { lnum = lnum, kind = kind, text = data.lines[lnum] }
        end
      end
    end
  end

  -- One entry per source file (no repetition), preferring a real link as the
  -- representative reference.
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

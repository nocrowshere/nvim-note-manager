-- Backlinks: notes that reference the current note, either with a [[wikilink]]
-- or as an unlinked mention of its name/alias.
local links = require("note-manager.links")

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
          found[#found + 1] = s
        end
        init = e + 1
      end
    end
  end
  return found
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
  local ctx = links.context(bufnr, opts.root)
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

  local entries = {}
  for _, item in ipairs(ctx.items) do
    if item.data.path ~= current_path then
      local ok, lines = pcall(vim.fn.readfile, item.data.path)
      if ok then
        local dir = item.data.rel:match("^(.*)/[^/]*$") or ""
        local in_fence = false
        for i, line in ipairs(lines) do
          local fence = line:match("^%s*([`~][`~][`~]+)")
          if fence then
            in_fence = not in_fence
          elseif not in_fence then
            local kind
            local parsed = line:find("[[", 1, true) and links.links_in_line(line) or {}

            for _, link in ipairs(parsed) do
              local candidates = index.resolve(ctx.index, link.file, dir)
              for _, candidate in ipairs(candidates) do
                if candidate == current_path then
                  kind = "link"
                  break
                end
              end
              if kind then
                break
              end
            end

            if not kind and #names > 0 then
              local spans = {}
              for _, link in ipairs(parsed) do
                spans[#spans + 1] = { s = link.start_col + 1, e = link.end_col }
              end
              if #find_mentions(line, names, spans) > 0 then
                kind = "mention"
              end
            end

            if kind then
              entries[#entries + 1] = {
                path = item.data.path,
                rel = item.data.rel,
                lnum = i,
                text = line,
                kind = kind,
              }
            end
          end
        end
      end
    end
  end

  table.sort(entries, function(a, b)
    if a.rel ~= b.rel then
      return a.rel < b.rel
    end
    return a.lnum < b.lnum
  end)
  return entries, ctx.root
end

return M

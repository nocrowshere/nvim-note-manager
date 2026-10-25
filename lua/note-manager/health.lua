-- Vault health metrics for the dashboard block: orphans, broken links, stale
-- notes, unplaced notes, and auto-hub candidates.
local M = {}

local TTL = 5000
local cache = {}

---Forget cached metrics (call after writing).
function M.invalidate()
  cache = {}
end

local function config()
  return require("note-manager.config").get()
end

---Compute (and cache) health metrics for a root.
---@param root string
---@return table
function M.metrics(root)
  local cached = cache[root]
  if cached and (vim.uv.now() - cached.time) < TTL then
    return cached
  end

  local sources = require("note-manager.sources.files")
  local cache_mod = require("note-manager.cache")
  local index_mod = require("note-manager.index")
  local backlinks = require("note-manager.backlinks")
  local maps = require("note-manager.maps")

  local _, items = sources.get({ root = root })
  local data = cache_mod.load(root) or { files = {} }
  local idx = index_mod.build(items)

  local images = require("note-manager.images")
  local rels, links, tags, items_by_rel = {}, {}, {}, {}
  for _, item in ipairs(items) do
    if not sources.hidden(item.data.rel, item.data.tags) then
      local rel = item.data.rel
      rels[#rels + 1] = rel
      items_by_rel[rel] = item
      local entry = data.files[rel]
      local raw = (entry and entry.links) or backlinks.scan_links(item.data.path)
      -- Only links to notes count; image embeds are attachments, not hubs.
      local note_links = {}
      for _, link in ipairs(raw) do
        if not (link.f and images.is_image(link.f)) then
          note_links[#note_links + 1] = link
        end
      end
      links[rel] = note_links
      tags[rel] = item.data.tags or {}
    end
  end

  -- Incoming links and broken targets.
  local incoming, broken = {}, 0
  local broken_list = {}
  for _, rel in ipairs(rels) do
    local dir = rel:match("^(.*)/[^/]*$") or ""
    for _, link in ipairs(links[rel] or {}) do
      if link.f and link.f ~= "" then
        local candidates = index_mod.resolve(idx, link.f, dir)
        if #candidates >= 1 then
          local target = candidates[1]:sub(#root + 2)
          incoming[target] = (incoming[target] or 0) + 1
        else
          broken = broken + 1
          broken_list[#broken_list + 1] = {
            rel = rel,
            path = root .. "/" .. rel,
            lnum = link.lm or 1,
            target = link.f,
          }
        end
      end
    end
  end

  local orphans, no_out, untagged, stale, unplaced, split, unextracted = 0, 0, 0, 0, 0, 0, 0
  local orphan_list, no_out_list, untagged_list = {}, {}, {}
  local unplaced_list, split_list, unextracted_list, stale_list = {}, {}, {}, {}
  local auto = {}
  local cutoff = os.time() - (config().stale_days or 90) * 86400
  local split_min = config().split_min_bytes or 4000
  local marker = (config().reference_marker or "reference/unextracted"):lower()

  for _, rel in ipairs(rels) do
    local path = root .. "/" .. rel
    if (incoming[rel] or 0) == 0 then
      orphans = orphans + 1
      orphan_list[#orphan_list + 1] = { rel = rel, path = path }
    end
    local out = #(links[rel] or {})
    if out == 0 then
      no_out = no_out + 1
      no_out_list[#no_out_list + 1] = { rel = rel, path = path }
    end
    if #(tags[rel] or {}) == 0 then
      untagged = untagged + 1
      untagged_list[#untagged_list + 1] = { rel = rel, path = path }
    end
    if #maps.parents(root, rel) == 0 then
      unplaced = unplaced + 1
      unplaced_list[#unplaced_list + 1] = { rel = rel, path = path }
    end

    local size = vim.fn.getfsize(path)
    if size and size >= split_min then
      split = split + 1
      split_list[#split_list + 1] = { rel = rel, path = path, size = size }
    end
    for _, t in ipairs(tags[rel] or {}) do
      if marker ~= "" and t:lower():sub(1, #marker) == marker then
        unextracted = unextracted + 1
        unextracted_list[#unextracted_list + 1] = { rel = rel, path = path }
        break
      end
    end

    local mtime = vim.fn.getftime(path)
    if mtime and mtime > 0 and mtime < cutoff then
      stale = stale + 1
      stale_list[#stale_list + 1] = { rel = rel, path = path, mtime = mtime }
    end

    if
      not maps.is_index(items_by_rel[rel])
      and not maps.index_excluded(items_by_rel[rel])
      and out >= (config().auto_hub_min_links or 8)
    then
      auto[#auto + 1] = { rel = rel, links = out }
    end
  end

  table.sort(auto, function(a, b)
    if a.links ~= b.links then
      return a.links > b.links
    end
    return a.rel < b.rel
  end)
  local function by_rel(a, b)
    return a.rel < b.rel
  end
  for _, list in ipairs({
    orphan_list,
    no_out_list,
    untagged_list,
    unplaced_list,
    split_list,
    unextracted_list,
    stale_list,
  }) do
    table.sort(list, by_rel)
  end
  table.sort(broken_list, function(a, b)
    if a.rel ~= b.rel then
      return a.rel < b.rel
    end
    return a.lnum < b.lnum
  end)

  local result = {
    time = vim.uv.now(),
    total = #rels,
    orphans = orphans,
    no_out = no_out,
    broken = broken,
    untagged = untagged,
    stale = stale,
    unplaced = unplaced,
    split = split,
    unextracted = unextracted,
    auto_hub = auto,
    orphan_list = orphan_list,
    no_out_list = no_out_list,
    untagged_list = untagged_list,
    unplaced_list = unplaced_list,
    split_list = split_list,
    unextracted_list = unextracted_list,
    stale_list = stale_list,
    broken_list = broken_list,
  }
  cache[root] = result
  return result
end

---Virtual-line chunks for the health block.
---@param root string
---@return table[] virt_lines
function M.lines(root)
  local m = M.metrics(root)
  local top = config().health_top or 5
  local out = {
    { { "Vault health", "Title" } },
    { { "  orphans        ", "Comment" }, { tostring(m.orphans), "Number" }, { "   unplaced  ", "Comment" }, { tostring(m.unplaced), "Number" } },
    { { "  no outbound    ", "Comment" }, { tostring(m.no_out), "Number" }, { "   untagged  ", "Comment" }, { tostring(m.untagged), "Number" } },
    { { "  broken targets ", "Comment" }, { tostring(m.broken), "Number" }, { "   stale     ", "Comment" }, { tostring(m.stale), "Number" } },
    { { "  split cands    ", "Comment" }, { tostring(m.split), "Number" }, { "   unextracted refs ", "Comment" }, { tostring(m.unextracted), "Number" } },
  }
  if #m.auto_hub > 0 then
    out[#out + 1] = { { "Auto-hub candidates — tag them #index?", "Comment" } }
    for i = 1, math.min(top, #m.auto_hub) do
      local c = m.auto_hub[i]
      out[#out + 1] = {
        { "  " .. vim.fn.fnamemodify(c.rel, ":t:r"), "NoteManagerLink" },
        { "  " .. c.rel, "Comment" },
        { "  (" .. c.links .. ")", "Number" },
      }
    end
  end
  return out
end

return M

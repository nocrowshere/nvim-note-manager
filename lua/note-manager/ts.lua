-- Treesitter helpers for link rendering.
--
-- Collects byte ranges for standard markdown link labels, autolinks, link
-- destinations and code (so links inside code can be skipped). Returns nil
-- when treesitter or a needed parser/query is unavailable, letting the caller
-- fall back to regex matching.
local M = {}

local INLINE_QUERY = [[
  (inline_link (link_text) @label (link_destination) @dest)
  (full_reference_link (link_text) @label (link_label) @dest)
  (collapsed_reference_link (link_text) @label)
  (shortcut_link (link_text) @label)
  (image (image_description) @label (link_destination) @dest)
  (uri_autolink) @uri
  (code_span) @code
]]

local BLOCK_QUERY = [[
  (fenced_code_block) @code
  (indented_code_block) @code
]]

local QUERIES = {
  markdown_inline = INLINE_QUERY,
  markdown = BLOCK_QUERY,
}

---@param ranges table[]
---@param r table
local function push(ranges, node, trim)
  local sr, sc, er, ec = node:range()
  if trim and trim > 0 then
    sc = sc + trim
    ec = ec - trim
  end
  if er > sr or ec > sc then
    ranges[#ranges + 1] = { sr = sr, sc = sc, er = er, ec = ec }
  end
end

---Collect link/code ranges for a buffer.
---@param bufnr integer
---@return table|nil { labels, uris, dests, code } (lists of {sr,sc,er,ec})
function M.collect(bufnr)
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, "markdown")
  if not ok or not parser then
    return nil
  end
  if not pcall(parser.parse, parser, true) then
    return nil
  end

  local queries = {}
  for lang, src in pairs(QUERIES) do
    local qok, query = pcall(vim.treesitter.query.parse, lang, src)
    if not qok then
      return nil
    end
    queries[lang] = query
  end

  local out = { labels = {}, uris = {}, dests = {}, code = {} }
  local okk = pcall(function()
    parser:for_each_tree(function(tree, lang)
      local name = lang:lang()
      local query = queries[name]
      if not query then
        return
      end
      for id, node in query:iter_captures(tree:root(), bufnr) do
        local capture = query.captures[id]
        if capture == "label" then
          push(out.labels, node)
        elseif capture == "dest" then
          push(out.dests, node)
        elseif capture == "uri" then
          push(out.uris, node, 1) -- strip the surrounding < >
        elseif capture == "code" then
          push(out.code, node)
        end
      end
    end)
  end)
  if not okk then
    return nil
  end
  return out
end

return M

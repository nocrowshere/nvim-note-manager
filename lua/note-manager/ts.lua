-- Treesitter helpers for link rendering and link scanning.
--
-- Collects byte ranges for standard markdown link labels, autolinks, link
-- destinations and code (so links inside code can be skipped). Returns nil
-- when treesitter or a needed parser/query is unavailable.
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
---@param node TSNode
---@param trim integer|nil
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

local function build_queries()
  local queries = {}
  for lang, src in pairs(QUERIES) do
    local ok, query = pcall(vim.treesitter.query.parse, lang, src)
    if not ok then
      return nil
    end
    queries[lang] = query
  end
  return queries
end

---@param parser vim.treesitter.LanguageTree
---@param source integer|string buffer or string the tree belongs to
---@return table|nil
local function collect_from(parser, source)
  local queries = build_queries()
  if not queries then
    return nil
  end

  local out = { labels = {}, uris = {}, dests = {}, code = {} }
  local ok = pcall(function()
    parser:for_each_tree(function(tree, lang)
      local name = lang:lang()
      local query = queries[name]
      if not query then
        return
      end
      for id, node in query:iter_captures(tree:root(), source) do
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
  if not ok then
    return nil
  end
  return out
end

---Collect link/code ranges for a buffer.
---@param bufnr integer
---@return table|nil { labels, uris, dests, code }
function M.collect(bufnr)
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, "markdown")
  if not ok or not parser then
    return nil
  end
  if not pcall(parser.parse, parser, true) then
    return nil
  end
  return collect_from(parser, bufnr)
end

---Collect link/code ranges for a string (no buffer needed).
---@param content string
---@return table|nil { labels, uris, dests, code }
function M.collect_string(content)
  local ok, parser = pcall(vim.treesitter.get_string_parser, content, "markdown")
  if not ok or not parser then
    return nil
  end
  if not pcall(parser.parse, parser, true) then
    return nil
  end
  return collect_from(parser, content)
end

return M

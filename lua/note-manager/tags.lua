-- Tag parsing and matching for `#tag` search restrictions.
--
-- A query can mix plain text with tag filters:
--   "#music/analysis foo"  ->  notes tagged music/analysis (or a subtag)
--                               whose path/alias matches "foo"
local M = {}

---Normalize a tag: lowercase, strip a leading '#', trim slashes/space.
---@param tag string
---@return string
function M.normalize(tag)
  tag = vim.trim(tag)
  tag = tag:gsub("^#+", "")
  tag = tag:gsub("/+$", "")
  return tag:lower()
end

---Split a prompt into fuzzy `text` and tag `filters`.
---Whitespace-separated terms beginning with '#' are tag filters (ANDed);
---everything else is re-joined into the text query.
---@param prompt string
---@return string text
---@return string[] filters  normalized tags
function M.parse_query(prompt)
  local words, filters = {}, {}
  for word in prompt:gmatch("%S+") do
    if word:sub(1, 1) == "#" and #word > 1 then
      local tag = M.normalize(word)
      if tag ~= "" then
        filters[#filters + 1] = tag
      end
    else
      words[#words + 1] = word
    end
  end
  return table.concat(words, " "), filters
end

---Does `tag` satisfy `filter`? Exact match or subtag (filter/...).
local function tag_matches(tag, filter)
  return tag == filter or tag:sub(1, #filter + 1) == filter .. "/"
end

---Do the note's tags satisfy every filter? (filters are ANDed)
---@param note_tags string[]
---@param filters string[]  normalized
---@return boolean
function M.matches(note_tags, filters)
  if #filters == 0 then
    return true
  end
  for _, filter in ipairs(filters) do
    local f = M.normalize(filter)
    if f ~= "" then
      local ok = false
      for _, tag in ipairs(note_tags) do
        if tag_matches(M.normalize(tag), f) then
          ok = true
          break
        end
      end
      if not ok then
        return false
      end
    end
  end
  return true
end

return M

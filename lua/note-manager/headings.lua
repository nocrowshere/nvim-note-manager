-- Heading helpers shared by extraction and unfolding.
local M = {}

---Parse a markdown heading line.
---@param line string
---@return integer|nil level
---@return string|nil text
function M.info(line)
  local hashes, text = line:match("^(#+)%s*(.-)%s*#*%s*$")
  if not hashes then
    return nil
  end
  return #hashes, text
end

---Shift a heading line's level by `delta` (never below 1). Non-headings and
---`delta == 0` are returned unchanged.
---@param line string
---@param delta integer
---@return string
function M.shift(line, delta)
  if delta == 0 then
    return line
  end
  return (line:gsub("^(#+)%s", function(hashes)
    return string.rep("#", math.max(1, #hashes + delta)) .. " "
  end))
end

return M

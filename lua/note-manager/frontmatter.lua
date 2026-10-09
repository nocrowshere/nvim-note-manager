-- Read/write YAML frontmatter keys in a buffer.
local M = {}

---1-based `[open, close]` lines of the frontmatter block, or nil.
---@param lines string[]
---@return integer|nil open
---@return integer|nil close
local function frontmatter(lines)
  if #lines == 0 then
    return nil
  end
  local first = lines[1]:gsub("^\r", "")
  if first:sub(1, 3) == "\239\187\191" then
    first = first:sub(4)
  end
  if vim.trim(first) ~= "---" then
    return nil
  end
  for i = 2, #lines do
    local line = lines[i]:gsub("\r$", "")
    if line == "---" or line == "..." then
      return 1, i
    end
  end
  return nil
end

---Value of a frontmatter key in the buffer, or nil.
---@param bufnr integer|nil
---@param key string
---@return string|nil
function M.get(bufnr, key)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local open, close = frontmatter(lines)
  if not open or not close then
    return nil
  end
  for i = open + 1, close - 1 do
    local k, v = lines[i]:match("^%s*([%w_%-%.]+)%s*:%s*(.*)$")
    if k and k:lower() == key:lower() then
      return vim.trim(v)
    end
  end
  return nil
end

---Set a frontmatter key (update or insert). Returns true if the buffer changed.
---@param bufnr integer|nil
---@param key string
---@param value string|number
---@return boolean
function M.set(bufnr, key, value)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local open, close = frontmatter(lines)
  local text = key .. ": " .. tostring(value)

  if open and close then
    for i = open + 1, close - 1 do
      if lines[i]:match("^%s*" .. vim.pesc(key) .. "%s*:") then
        if lines[i] == text then
          return false
        end
        vim.api.nvim_buf_set_lines(bufnr, i - 1, i, false, { text })
        return true
      end
    end
    vim.api.nvim_buf_set_lines(bufnr, close - 1, close - 1, false, { text })
    return true
  end

  vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, { "---", text, "---", "" })
  return true
end

---Add a tag to the frontmatter `tags` list (block or inline). Returns true if
---the buffer changed.
---@param bufnr integer|nil
---@param tag string
---@return boolean
function M.add_tag(bufnr, tag)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local open, close = frontmatter(lines)

  if not open or not close then
    vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, { "---", "tags: [" .. tag .. "]", "---", "" })
    return true
  end

  for i = open + 1, close - 1 do
    local key, rest = lines[i]:match("^%s*([%w_%-%.]+)%s*:%s*(.*)$")
    if key and (key:lower() == "tags" or key:lower() == "tag") then
      if rest == "" then
        -- Block list: append after the last item.
        local j = i + 1
        while j <= close - 1 and lines[j]:match("^%s*%-%s*") do
          j = j + 1
        end
        vim.api.nvim_buf_set_lines(bufnr, j - 1, j - 1, false, { "  - " .. tag })
        return true
      elseif rest:sub(1, 1) == "[" and rest:sub(-1) == "]" then
        local inner = rest:sub(2, -2)
        for _, part in ipairs(vim.split(inner, ",", { trimempty = true })) do
          if vim.trim(part) == tag then
            return false
          end
        end
        local value = inner == "" and tag or (inner .. ", " .. tag)
        vim.api.nvim_buf_set_lines(bufnr, i - 1, i, false, { key .. ": [" .. value .. "]" })
        return true
      else
        if rest == tag then
          return false
        end
        vim.api.nvim_buf_set_lines(bufnr, i - 1, i, false, { key .. ": [" .. rest .. ", " .. tag .. "]" })
        return true
      end
    end
  end

  vim.api.nvim_buf_set_lines(bufnr, close - 1, close - 1, false, { "tags: [" .. tag .. "]" })
  return true
end

---Remove a tag from the frontmatter `tags` list. Returns true if changed.
---@param bufnr integer|nil
---@param tag string
---@return boolean
function M.remove_tag(bufnr, tag)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local open, close = frontmatter(lines)
  if not open or not close then
    return false
  end

  for i = open + 1, close - 1 do
    local key, rest = lines[i]:match("^%s*([%w_%-%.]+)%s*:%s*(.*)$")
    if key and (key:lower() == "tags" or key:lower() == "tag") then
      if rest == "" then
        -- Block list: collect matching item lines, delete from the bottom up.
        local remove = {}
        local j = i + 1
        while j <= close - 1 do
          local item = lines[j]:match("^%s*%-%s*(.*)$")
          if not item then
            break
          end
          if vim.trim(item) == tag then
            remove[#remove + 1] = j
          end
          j = j + 1
        end
        for k = #remove, 1, -1 do
          vim.api.nvim_buf_set_lines(bufnr, remove[k] - 1, remove[k], false, {})
        end
        return #remove > 0
      elseif rest:sub(1, 1) == "[" and rest:sub(-1) == "]" then
        local kept = {}
        for _, part in ipairs(vim.split(rest:sub(2, -2), ",", { trimempty = true })) do
          if vim.trim(part) ~= tag then
            kept[#kept + 1] = vim.trim(part)
          end
        end
        vim.api.nvim_buf_set_lines(bufnr, i - 1, i, false, { key .. ": [" .. table.concat(kept, ", ") .. "]" })
        return true
      elseif rest == tag then
        vim.api.nvim_buf_set_lines(bufnr, i - 1, i, false, {})
        return true
      end
    end
  end
  return false
end

---Replace tag `old` with `new` in the frontmatter. Returns true if changed.
---@param bufnr integer|nil
---@param old string
---@param new string
---@return boolean
function M.rename_tag(bufnr, old, new)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local removed = M.remove_tag(bufnr, old)
  local added = M.add_tag(bufnr, new)
  return removed or added
end

return M

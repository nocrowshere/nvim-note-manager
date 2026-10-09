-- Minimal YAML frontmatter parsing for note metadata.
--
-- Only what the plugin needs today: extract `aliases` (and `alias`) so they can
-- be included in the fuzzy search. No YAML dependency; reads only the first
-- few lines of a file.
local M = {}

local BOM = "\239\187\191"

local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function strip_quotes(s)
  s = trim(s)
  if #s >= 2 then
    local first, last = s:sub(1, 1), s:sub(-1)
    if (first == '"' and last == '"') or (first == "'" and last == "'") then
      s = s:sub(2, -2)
    end
  end
  return s
end

---Remove a trailing `# comment`, ignoring `#` inside quotes.
local function strip_comment(s)
  local in_single, in_double = false, false
  for i = 1, #s do
    local c = s:sub(i, i)
    if c == '"' and not in_single then
      in_double = not in_double
    elseif c == "'" and not in_double then
      in_single = not in_single
    elseif c == "#" and not in_single and not in_double then
      if i == 1 or s:sub(i - 1, i - 1):match("%s") then
        return s:sub(1, i - 1)
      end
    end
  end
  return s
end

---Split a comma-separated list, respecting quotes.
local function split_inline_list(inner)
  local out, cur = {}, {}
  local in_single, in_double = false, false
  for i = 1, #inner do
    local c = inner:sub(i, i)
    if c == '"' and not in_single then
      in_double = not in_double
      cur[#cur + 1] = c
    elseif c == "'" and not in_double then
      in_single = not in_single
      cur[#cur + 1] = c
    elseif c == "," and not in_single and not in_double then
      out[#out + 1] = table.concat(cur)
      cur = {}
    else
      cur[#cur + 1] = c
    end
  end
  if #cur > 0 then
    out[#out + 1] = table.concat(cur)
  end
  return out
end

---Collect the frontmatter body lines, or nil when there is none.
local function frontmatter_body(lines)
  if #lines == 0 then
    return nil
  end
  local first = lines[1]:gsub("^\r", "")
  if first:sub(1, #BOM) == BOM then
    first = first:sub(#BOM + 1)
  end
  if trim(first:gsub("\r$", "")) ~= "---" then
    return nil
  end
  local body = {}
  for i = 2, #lines do
    local line = lines[i]:gsub("\r$", "")
    if line == "---" or line == "..." then
      return body
    end
    body[#body + 1] = line
  end
  return nil -- no closing delimiter inside the read window
end

local function parse_list(body, keys, opts)
  opts = opts or {}
  local wanted = {}
  for _, k in ipairs(keys) do
    wanted[k:lower()] = true
  end

  local values, seen = {}, {}
  local function add(value)
    local v = strip_quotes(value)
    if v ~= "" and not seen[v] then
      seen[v] = true
      values[#values + 1] = v
    end
  end

  local i = 1
  while i <= #body do
    local key, rest = body[i]:match("^([%w_%-%.]+)%s*:%s*(.*)$")
    if key and wanted[key:lower()] then
      if rest == "" then
        -- Block list:
        --   aliases:
        --     - Foo
        --     - Bar
        local j = i + 1
        while j <= #body do
          local item = body[j]:match("^%s*%-%s*(.*)$")
          if not item then
            break
          end
          add(strip_comment(item))
          j = j + 1
        end
        i = j
      else
        local value = trim(strip_comment(rest))
        if value:sub(1, 1) == "[" and value:sub(-1) == "]" then
          for _, part in ipairs(split_inline_list(value:sub(2, -2))) do
            add(part)
          end
        elseif opts.split_commas then
          for _, part in ipairs(split_inline_list(value)) do
            add(part)
          end
        else
          add(value)
        end
        i = i + 1
      end
    else
      i = i + 1
    end
  end
  return values
end

---Parse all frontmatter keys into a property map. Scalars become strings;
---block/inline lists become string arrays.
---@param body string[]
---@return table<string, string|string[]>
local function parse_properties(body)
  local props = {}
  local i = 1
  while i <= #body do
    local key, rest = body[i]:match("^([%w_%-%.]+)%s*:%s*(.*)$")
    if key then
      local k = key:lower()
      if rest == "" then
        local list, j = {}, i + 1
        while j <= #body do
          local item = body[j]:match("^%s*%-%s*(.*)$")
          if not item then
            break
          end
          local value = strip_quotes(strip_comment(item))
          if value ~= "" then
            list[#list + 1] = value
          end
          j = j + 1
        end
        props[k] = list
        i = j
      else
        local value = trim(strip_comment(rest))
        if value:sub(1, 1) == "[" and value:sub(-1) == "]" then
          local list = {}
          for _, part in ipairs(split_inline_list(value:sub(2, -2))) do
            local item = strip_quotes(part)
            if item ~= "" then
              list[#list + 1] = item
            end
          end
          props[k] = list
        else
          props[k] = strip_quotes(value)
        end
        i = i + 1
      end
    else
      i = i + 1
    end
  end
  return props
end

---Read note metadata: frontmatter `aliases`, `tags`, and all scalar/list
---properties.
---@param path string
---@param opts table|nil { alias_keys, tag_keys, max_lines }
---@return table { aliases = string[], tags = string[], properties = table }
function M.read(path, opts)
  opts = opts or {}
  local max_lines = opts.max_lines or 60
  local alias_keys = opts.alias_keys or { "aliases", "alias" }
  local tag_keys = opts.tag_keys or { "tags", "tag" }

  local ok, lines = pcall(vim.fn.readfile, path, "", max_lines)
  if not ok or type(lines) ~= "table" then
    return { aliases = {}, tags = {}, properties = {} }
  end

  local body = frontmatter_body(lines)
  if not body then
    return { aliases = {}, tags = {}, properties = {} }
  end
  return {
    aliases = parse_list(body, alias_keys),
    tags = parse_list(body, tag_keys, { split_commas = true }),
    properties = parse_properties(body),
  }
end

return M

-- Template rendering for new notes.
--
-- Supports the placeholders used in the vault templates:
--   {{title}}, {{date}}, {{date:FMT}}            (core "Templates" style)
-- and a small subset of Obsidian Templater:
--   <% tp.file.creation_date("FMT") %>           (expression)
--   <%* ... tR += "literal" ... %>                (statement, output only)
--   <%* tR += `${title}` %>
-- Other JS (let/if/await/prompts/rename) is ignored.
local M = {}

local TOKENS = {
  YYYY = "%Y",
  YY = "%y",
  MMMM = "%B",
  MMM = "%b",
  MM = "%m",
  DD = "%d",
  HH = "%H",
  hh = "%I",
  mm = "%M",
  ss = "%S",
}

local ORDER = { "YYYY", "MMMM", "MMM", "MM", "YY", "DD", "HH", "hh", "mm", "ss" }

---Format `ts` with a moment.js-style pattern (subset).
---@param fmt string
---@param ts integer|nil
---@return string
function M.date(fmt, ts)
  ts = ts or os.time()
  local out = {}
  local i, n = 1, #fmt
  while i <= n do
    local matched = false
    for _, tok in ipairs(ORDER) do
      if fmt:sub(i, i + #tok - 1) == tok then
        out[#out + 1] = TOKENS[tok]
        i = i + #tok
        matched = true
        break
      end
    end
    if not matched then
      local c = fmt:sub(i, i)
      if c == "M" then
        out[#out + 1] = "%m"
      elseif c == "D" then
        out[#out + 1] = "%d"
      elseif c == "H" then
        out[#out + 1] = "%H"
      else
        out[#out + 1] = c
      end
      i = i + 1
    end
  end
  return os.date(table.concat(out), ts)
end

local function eval_expr(expr, ctx)
  expr = vim.trim(expr)

  local s = expr:match('^"(.*)"$') or expr:match("^'(.*)'$")
  if s then
    return s
  end

  local t = expr:match("^`(.*)`$")
  if t then
    return (t:gsub("%${([^}]+)}", function(inner)
      return eval_expr(inner, ctx)
    end))
  end

  local f = expr:match('tp%.file%.creation_date%s*%(%s*["\'](.-)["\']%s*%)')
    or expr:match('tp%.date%.now%s*%(%s*["\'](.-)["\']%s*%)')
  if f then
    return M.date(f, ctx.time)
  end
  if expr == "title" or expr == "tp.file.title" then
    return ctx.title or ""
  end
  if expr == "date" then
    return M.date(ctx.date_format or "YYYY-MM-DD", ctx.time)
  end
  return ""
end

local function render_templater(text, ctx)
  local out = {}
  local i = 1
  while true do
    local s = text:find("<%", i, true)
    if not s then
      out[#out + 1] = text:sub(i)
      break
    end
    out[#out + 1] = text:sub(i, s - 1)

    local e = text:find("%>", s + 2, true)
    if not e then
      out[#out + 1] = text:sub(s)
      break
    end

    local block = text:sub(s + 2, e - 1)
    if block:sub(1, 1) == "*" then
      -- Statement block: only honour `tR += <expr>`.
      local body = block:sub(2)
      local pos = 1
      while true do
        local _, te = body:find("tR%s*%+=%s*", pos)
        if not te then
          break
        end
        local start = te + 1
        local semi = body:find(";", start, true)
        local nl = body:find("\n", start, true)
        local stop = #body
        if semi and nl then
          stop = math.min(semi, nl) - 1
        elseif semi then
          stop = semi - 1
        elseif nl then
          stop = nl - 1
        end
        out[#out + 1] = eval_expr(body:sub(start, stop), ctx)
        pos = stop + 1
      end
    else
      out[#out + 1] = eval_expr(block, ctx)
    end
    i = e + 2
  end
  return table.concat(out)
end

---Render a template string with `ctx = { title, date_format, time }`.
---@param text string
---@param ctx table
---@return string
function M.render(text, ctx)
  ctx = ctx or {}
  ctx.time = ctx.time or os.time()

  local out = render_templater(text, ctx)
  out = out:gsub("{{%s*title%s*}}", function()
    return ctx.title or ""
  end)
  out = out:gsub("{{%s*date%s*}}", function()
    return M.date(ctx.date_format or "YYYY-MM-DD", ctx.time)
  end)
  out = out:gsub("{{%s*date:%s*([^}]-)%s*}}", function(fmt)
    return M.date(vim.trim(fmt), ctx.time)
  end)

  local content = ctx.content or ""
  if content == "" then
    -- Drop the marker line (and, when it sits on its own line, the leftover
    -- blank so an empty body leaves clean spacing).
    out = out:gsub("[ \t]*{{%s*content%s*}}[ \t]*\n?", "")
    out = out:gsub("\n\n\n+", "\n\n")
  else
    out = out:gsub("{{%s*content%s*}}", function()
      return content
    end)
  end
  return out
end

local function ancestors(from_dir, root)
  local dirs = {}
  local dir = from_dir
  while dir and dir ~= "" do
    dirs[#dirs + 1] = dir
    if dir == root then
      break
    end
    local parent = vim.fn.fnamemodify(dir, ":h")
    if parent == dir then
      break
    end
    dir = parent
  end
  return dirs
end

---Read a template file, searching from `from_dir` up to `root`.
---@param root string
---@param name string|nil template name (without extension)
---@param from_dir string|nil
---@return string|nil content
---@return string|nil path
function M.load(root, name, from_dir)
  local config = require("note-manager.config").get()
  local tdir = config.template_dir or "Templates"
  local tname = name or config.template or "Base"

  local dirs = ancestors(from_dir or root, root)
  if #dirs == 0 or dirs[#dirs] ~= root then
    dirs[#dirs + 1] = root
  end

  for _, dir in ipairs(dirs) do
    local path = (dir ~= "" and (dir .. "/") or "") .. tdir .. "/" .. tname .. ".md"
    if vim.fn.filereadable(path) == 1 then
      return table.concat(vim.fn.readfile(path), "\n"), path
    end
  end
  return nil
end

---Render the configured template for `title`.
---@param root string
---@param title string
---@param from_dir string|nil
---@param name string|nil
---@param content string|nil body inserted at {{content}}
---@return string|nil
function M.render_for(root, title, from_dir, name, content)
  local text = M.load(root, name, from_dir)
  if not text then
    return nil
  end
  local config = require("note-manager.config").get()
  return M.render(text, {
    title = title,
    date_format = config.date_format or "YYYY-MM-DD",
    time = os.time(),
    content = content,
  })
end

return M

-- Image embed support.
--
-- Rendering itself is done by image.nvim (kitty graphics). Hand it the
-- markdown integration's `resolve_image_path` so Obsidian `![[img.png]]`
-- embeds resolve the Obsidian way, and open images when a link is followed.
local M = {}

local function config()
  return require("note-manager.config").get()
end

---@param path string
---@return string
local function ext(path)
  return (path:match("%.([^./]+)$") or ""):lower()
end

---Is this target an image (by extension)?
---@param path string
---@return boolean
function M.is_image(path)
  if type(path) ~= "string" or path == "" then
    return false
  end
  local e = ext(path)
  for _, known in ipairs(config().image_extensions or {}) do
    if e == known:lower() then
      return true
    end
  end
  return false
end

---True when a configured image.nvim is available (`:ImageReport` is created in
---its setup).
---@return boolean
function M.backend()
  return vim.fn.exists(":ImageReport") == 2
end

local function readable(path)
  return path ~= nil and path ~= "" and vim.fn.filereadable(path) == 1
end

local function vault_root(document_path)
  local dir = vim.fn.fnamemodify(document_path, ":h")
  local root = require("note-manager.git").root(dir)
  return root or dir
end

---Strip an Obsidian size suffix: `img.png|300` -> `img.png`.
local function strip_size(path)
  return (path:gsub("|.*$", ""))
end

---Resolve a relative image path against the document, then the vault (including
---a recursive basename search for attachment folders).
---@param document_path string
---@param rel string
---@return string|nil
function M.find(document_path, rel)
  -- A rendered drawing may be stale; refresh it before falling through to the
  -- normal image lookup. This is what makes `![[draw.png]]` auto-render.
  local ok, drawing = pcall(
    require("note-manager.drawings").ensure_render,
    document_path,
    rel
  )
  if ok and drawing then
    return drawing
  end

  local doc_dir = vim.fn.fnamemodify(document_path, ":h")

  local direct = vim.fn.fnamemodify(doc_dir .. "/" .. rel, ":p")
  if readable(direct) then
    return direct
  end

  local root = vault_root(document_path)
  local at_root = vim.fn.fnamemodify(root .. "/" .. rel, ":p")
  if readable(at_root) then
    return at_root
  end

  local name = vim.fn.fnamemodify(rel, ":t")
  local pattern = "**/" .. vim.fn.escape(rel, "*?[]{}$")
  local matches = vim.fn.globpath(root, pattern, false, true)
  if #matches == 0 then
    matches = vim.fn.globpath(root, "**/" .. vim.fn.escape(name, "*?[]{}$"), false, true)
  end
  for _, match in ipairs(matches) do
    if readable(match) then
      return match
    end
  end
  return nil
end

---Write a `data:image/...;base64,...` URI to a temp file.
local function write_data_uri(uri)
  local b64 = uri:gsub("^data:image/[%w%+%-%.]+;base64,", "")
  local ok, decoded = pcall(vim.base64.decode, b64)
  if not ok or not decoded then
    return nil
  end
  local fmt = uri:match("^data:image/([%w%+%-%.]+)") or "png"
  local path = vim.fn.tempname() .. "." .. fmt
  local fd = io.open(path, "wb")
  if not fd then
    return nil
  end
  fd:write(decoded)
  fd:close()
  return path
end

---`resolve_image_path` for image.nvim's markdown integration. Returns nil for
---non-image targets (so `![[Some Note]]` note embeds are left alone).
---@param document_path string
---@param image_path string
---@param fallback fun(document: string, image: string): string
---@return string|nil
function M.resolve(document_path, image_path, fallback)
  if type(image_path) ~= "string" or image_path == "" then
    return nil
  end
  if not config().render_images then
    return nil
  end

  local url = strip_size(image_path)

  -- `#cursor` is handled by the separate cursor-only integration.
  if url:match("#cursor$") then
    return nil
  end

  if url:sub(1, 5) == "data:" then
    return write_data_uri(url)
  end
  if url:match("^https?://") then
    return url
  end
  if url:sub(1, 1) == "/" or url:sub(1, 1) == "~" then
    return vim.fn.fnamemodify(url, ":p")
  end
  if not M.is_image(url) then
    return nil
  end

  local found = M.find(document_path, url)
  if found then
    return found
  end
  -- Let image.nvim report the failure, but still try its own resolution.
  return fallback and fallback(document_path, url) or nil
end

---Open an image: full-window via image.nvim when available, else externally.
---@param path string|nil
---@return boolean
function M.open(path)
  if not readable(path) then
    vim.notify(("note_manager: image not found: %s"):format(tostring(path)), vim.log.levels.WARN)
    return false
  end

  local opener = config().image_opener
  if opener then
    if type(opener) == "function" then
      pcall(opener, path)
    else
      pcall(vim.cmd, opener .. " " .. vim.fn.fnameescape(path))
    end
    return true
  end

  if M.backend() then
    vim.cmd("edit " .. vim.fn.fnameescape(path))
    return true
  end

  local ok, cmd, err = pcall(vim.ui.open, path)
  if not ok or not cmd then
    vim.notify(("note_manager: could not open %s: %s"):format(path, err or "no opener"), vim.log.levels.WARN)
    return false
  end
  return true
end

return M

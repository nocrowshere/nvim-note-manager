-- Paste an image from the system clipboard into the vault and insert an
-- Obsidian embed (`![[name.png]]`) at the cursor.
local M = {}

local function config()
  return require("note-manager.config").get()
end

---Clipboard readers tried in order (stdout is redirected to the file).
---@return string[][]
local function candidates(command)
  command = command or config().paste_image_command
  if command then
    if type(command) == "string" then
      return { vim.split(command, "%s+", { trimempty = true }) }
    end
    return { command }
  end

  local out = {}
  if vim.fn.executable("wl-paste") == 1 then
    out[#out + 1] = { "wl-paste", "--type", "image/png" }
  end
  if vim.fn.executable("xclip") == 1 then
    out[#out + 1] = { "xclip", "-selection", "clipboard", "-t", "image/png", "-o" }
  end
  if vim.fn.executable("pngpaste") == 1 then
    out[#out + 1] = { "pngpaste", "-" }
  end
  return out
end

---Run `args`, writing stdout to `dest`. Returns true when bytes were written.
local function run_to(args, dest)
  local parts = {}
  for _, arg in ipairs(args) do
    parts[#parts + 1] = vim.fn.shellescape(arg)
  end
  local cmd = table.concat(parts, " ") .. " > " .. vim.fn.shellescape(dest) .. " 2>/dev/null"
  vim.fn.system(cmd)
  return vim.fn.getfsize(dest) > 0
end

---Write the clipboard image to `dest`. Returns false when nothing was written.
---@param dest string
---@param command string|string[]|nil override
---@return boolean
function M.read(dest, command)
  local list = candidates(command)
  if #list == 0 then
    vim.notify(
      "note_manager: no clipboard image tool found (install wl-clipboard, xclip, or pngpaste)",
      vim.log.levels.WARN
    )
    return false
  end
  for _, args in ipairs(list) do
    if run_to(args, dest) then
      return true
    end
    pcall(vim.fn.delete, dest)
  end
  return false
end

local function sanitize(name)
  name = vim.trim(name):gsub("^/+", ""):gsub("/+$", ""):gsub("//+", "/")
  local parts = {}
  for segment in name:gmatch("[^/]+") do
    segment = segment:gsub("[/\\:*?\"<>|]", "-")
    if segment ~= "." and segment ~= ".." then
      parts[#parts + 1] = segment
    end
  end
  return table.concat(parts, "/")
end

local function note_dir(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    return nil
  end
  return vim.fn.fnamemodify(path, ":h")
end

local function destination_dir(bufnr, override)
  if override and override ~= "" then
    return vim.fn.fnamemodify(override, ":p")
  end
  local dir = note_dir(bufnr)
  local sub = config().paste_image_dir
  if sub and sub ~= "" then
    local base = dir or vim.fn.getcwd()
    local root = require("note-manager.git").root(base) or base
    return vim.fn.fnamemodify(root .. "/" .. sub, ":p")
  end
  return dir or vim.fn.getcwd()
end

---Path of `to` relative to directory `from`.
local function relpath(from, to)
  local function parts(path)
    local out = {}
    for segment in vim.fn.fnamemodify(path, ":p"):gmatch("[^/]+") do
      out[#out + 1] = segment
    end
    return out
  end
  local a, b = parts(from), parts(to)
  local i = 1
  while i <= #a and i <= #b and a[i] == b[i] do
    i = i + 1
  end
  local out = {}
  for _ = i, #a do
    out[#out + 1] = ".."
  end
  for j = i, #b do
    out[#out + 1] = b[j]
  end
  return table.concat(out, "/")
end

local function insert_embed(bufnr, embed)
  local pos = vim.api.nvim_win_get_cursor(0)
  local row, col = pos[1] - 1, pos[2]
  vim.api.nvim_buf_set_text(bufnr, row, col, row, col, { embed })
  pcall(vim.api.nvim_win_set_cursor, 0, { row + 1, col + #embed })
end

---Paste a clipboard image and insert its embed. Prompts for a name unless
---`opts.name` is given.
---@param opts table|nil { name?, dir?, command? }
---@return string|nil path
function M.paste(opts)
  opts = opts or {}
  local bufnr = vim.api.nvim_get_current_buf()
  local images = require("note-manager.images")

  local function perform(raw)
    local name = vim.trim(raw or "")
    local ext = config().paste_image_extension or "png"
    if images.is_image(name) then
      ext = (name:match("%.([^.]+)$")):lower()
      name = name:gsub("%.[^.]+$", "")
    end
    name = sanitize(name)
    if name == "" then
      return nil
    end

    local dir = destination_dir(bufnr, opts.dir)
    local file = dir .. "/" .. name .. "." .. ext
    if vim.fn.filereadable(file) == 1 then
      vim.notify(("note_manager: %s already exists"):format(vim.fn.fnamemodify(file, ":.")), vim.log.levels.WARN)
      return nil
    end

    vim.fn.mkdir(vim.fn.fnamemodify(file, ":h"), "p")
    if not M.read(file, opts.command) then
      pcall(vim.fn.delete, file)
      vim.notify("note_manager: no image in the clipboard", vim.log.levels.WARN)
      return nil
    end

    local target = relpath(note_dir(bufnr) or dir, file)
    insert_embed(bufnr, "![[" .. target .. "]]")
    vim.notify(("note_manager: pasted %s"):format(target))
    return file
  end

  if opts.name and vim.trim(opts.name) ~= "" then
    return perform(opts.name)
  end
  vim.ui.input({ prompt = "Image name: " }, function(input)
    if input and vim.trim(input) ~= "" then
      perform(input)
    end
  end)
  return nil
end

return M

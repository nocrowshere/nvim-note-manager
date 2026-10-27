-- Excalidraw drawings: an editable source next to a rendered image.
--
--   ![[draw.png]]  -> rendered inline (image.nvim)
--   [[draw.png]]   -> a plain link; opening it opens the PNG
--   :NoteDrawingOpen / <leader>ow -> open or create draw.excalidraw
--
-- The source and render share a stem. Bare names are created under
-- `drawing_dir` as `Drawings/<name>/<name>.excalidraw` + `<name>.png`.
local M = {}

local render_cache = {}
local active = nil
local augroup

local BLANK_SOURCE = table.concat({
  '{"type":"excalidraw","version":2,"source":"https://excalidraw.com",',
  '"elements":[],"appState":{"gridSize":null,"viewBackgroundColor":"#ffffff"},"files":{}}',
})

local BLANK_SVG = table.concat({
  '<?xml version="1.0" standalone="no"?>',
  '<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">',
  '<svg xmlns="http://www.w3.org/2000/svg" width="800" height="600"></svg>',
})

local function config()
  return require("note-manager.config").get()
end

local function notify(msg, level)
  vim.notify("note_manager: " .. msg, level or vim.log.levels.INFO)
end

local function readable(path)
  return path ~= nil and path ~= "" and vim.fn.filereadable(path) == 1
end

local function source_exts()
  local out = config().drawing_source_exts
  if type(out) ~= "table" or #out == 0 then
    return { "excalidraw" }
  end
  return out
end

local function render_ext()
  return config().drawing_render_ext or "png"
end

local function svg_exts()
  local out = config().drawing_svg_exts
  if type(out) ~= "table" or #out == 0 then
    return { "excalidraw.svg", "svg" }
  end
  return out
end

---Is this a single-file Excalidraw SVG drawing?
---@param target string
---@return boolean
local function is_svg_target(target)
  local clean = (target:gsub("|.*$", "")):lower()
  for _, e in ipairs(svg_exts()) do
    e = e:lower()
    if clean:sub(-#e) == e then
      return true
    end
  end
  return false
end

local function svg_base(name)
  local lower = name:lower()
  for _, e in ipairs(svg_exts()) do
    e = e:lower()
    if lower:sub(-#e - 1) == "." .. e then
      return name:sub(1, #name - #e - 1)
    end
  end
  return vim.fn.fnamemodify(name, ":r")
end

---Resolve a single-file SVG target. Bare names default to Drawings/<name>.
---@param document_path string
---@param target string
---@param create boolean
---@return string|nil path
---@return table context
---@return boolean created
local function root_for(document_path)
  local dir = document_path ~= "" and vim.fn.fnamemodify(document_path, ":h") or vim.fn.getcwd()
  return require("note-manager.git").root(dir) or dir
end

local function svg_path(document_path, target, create)
  local clean = target:gsub("|.*$", "")
  local docdir = document_path ~= "" and vim.fn.fnamemodify(document_path, ":h") or vim.fn.getcwd()
  local root = root_for(document_path)
  local drawdir = config().drawing_dir or "Drawings"
  local absolute = clean:match("^/") ~= nil or clean:match("^~") ~= nil
  local has_dir = clean:match("/") ~= nil
  local name = vim.fn.fnamemodify(clean, ":t")
  local base = svg_base(name)
  local target_path

  if absolute then
    target_path = vim.fn.fnamemodify(clean, ":p")
  elseif has_dir and clean:match("^%.%.") then
    target_path = vim.fn.fnamemodify(docdir .. "/" .. clean, ":p")
  elseif has_dir then
    target_path = vim.fn.fnamemodify(root .. "/" .. clean, ":p")
  else
    target_path = vim.fn.fnamemodify(docdir .. "/" .. clean, ":p")
  end

  local candidates, seen = {}, {}
  local function add(path)
    if not path then
      return
    end
    path = vim.fn.fnamemodify(path, ":p")
    if not seen[path] then
      seen[path] = true
      candidates[#candidates + 1] = path
    end
  end
  if absolute or has_dir then
    add(target_path)
  end
  add(docdir .. "/" .. name)
  add(root .. "/" .. name)
  add(root .. "/" .. drawdir .. "/" .. name)
  add(root .. "/" .. drawdir .. "/" .. base .. "/" .. name)
  for _, path in ipairs(candidates) do
    if readable(path) then
      return path, { docdir = docdir, root = root, drawdir = drawdir, name = name, base = base }, false
    end
  end
  -- Shortest-path links may point at an attachment folder we do not guess.
  local matches = vim.fn.globpath(root, "**/" .. vim.fn.escape(name, "*?[]{}$"), false, true)
  for _, path in ipairs(matches) do
    if readable(path) then
      return vim.fn.fnamemodify(path, ":p"),
        { docdir = docdir, root = root, drawdir = drawdir, name = name, base = base },
        false
    end
  end
  if create then
    local path = (absolute or has_dir) and target_path or (root .. "/" .. drawdir .. "/" .. name)
    return path, { docdir = docdir, root = root, drawdir = drawdir, name = name, base = base }, true
  end
  return nil, { docdir = docdir, root = root, drawdir = drawdir, name = name, base = base }, false
end

local function stem(path)
  return (path:gsub("%.[^%.]+$", ""))
end

local function ext(path)
  return (path:match("%.([^./]+)$") or ""):lower()
end

---The drawing target under the cursor, or `opts.name`.
---@param opts table|nil
---@return string|nil target
---@return table|nil link
function M.target(opts)
  opts = opts or {}
  if opts.name and vim.trim(opts.name) ~= "" then
    return vim.trim(opts.name), nil
  end
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local link = require("note-manager.links").link_at_cursor(bufnr)
  if link and link.file and link.file ~= "" then
    return link.file, link
  end
  return nil, nil
end

local function context(document_path, target)
  local clean = target:gsub("|.*$", "")
  local docdir = document_path ~= "" and vim.fn.fnamemodify(document_path, ":h") or vim.fn.getcwd()
  local root = root_for(document_path)
  local drawdir = config().drawing_dir or "Drawings"
  local absolute = clean:match("^/") ~= nil or clean:match("^~") ~= nil
  local has_dir = clean:match("/") ~= nil
  local target_path

  if absolute then
    target_path = vim.fn.fnamemodify(clean, ":p")
  elseif has_dir and clean:match("^%.%.") then
    target_path = vim.fn.fnamemodify(docdir .. "/" .. clean, ":p")
  elseif has_dir then
    target_path = vim.fn.fnamemodify(root .. "/" .. clean, ":p")
  else
    target_path = vim.fn.fnamemodify(docdir .. "/" .. clean, ":p")
  end

  local name = vim.fn.fnamemodify(clean, ":t")
  return {
    clean = clean,
    docdir = docdir,
    root = root,
    drawdir = drawdir,
    absolute = absolute,
    has_dir = has_dir,
    target_path = target_path,
    target_dir = vim.fn.fnamemodify(target_path, ":h"),
    name = name,
    stem = vim.fn.fnamemodify(name, ":r"),
    ext = ext(name),
  }
end

local function source_candidates(ctx)
  local out, seen = {}, {}
  local function add(path)
    if not path or path == "" then
      return
    end
    path = vim.fn.fnamemodify(path, ":p")
    if not seen[path] then
      seen[path] = true
      out[#out + 1] = path
    end
  end

  local exts = source_exts()
  for _, e in ipairs(exts) do
    if ctx.ext == e:lower() then
      add(ctx.target_path)
    end
  end

  for _, e in ipairs(exts) do
    if ctx.has_dir then
      add(ctx.target_dir .. "/" .. ctx.stem .. "." .. e)
    end
    add(ctx.docdir .. "/" .. ctx.stem .. "." .. e)
    add(ctx.root .. "/" .. ctx.drawdir .. "/" .. ctx.stem .. "/" .. ctx.stem .. "." .. e)
    add(ctx.root .. "/" .. ctx.drawdir .. "/" .. ctx.stem .. "." .. e)
  end

  return out
end

local function create_source_path(ctx)
  local e = source_exts()[1] or "excalidraw"
  if ctx.ext == e:lower() then
    return ctx.target_path
  end
  if ctx.has_dir then
    return ctx.target_dir .. "/" .. ctx.stem .. "." .. e
  end
  -- If the image already exists next to the note, keep the source there.
  if readable(ctx.target_path) then
    return ctx.target_dir .. "/" .. ctx.stem .. "." .. e
  end
  return ctx.root .. "/" .. ctx.drawdir .. "/" .. ctx.stem .. "/" .. ctx.stem .. "." .. e
end

local function find_source(document_path, target, create)
  local ctx = context(document_path, target)
  for _, path in ipairs(source_candidates(ctx)) do
    if readable(path) then
      return path, ctx, false
    end
  end
  if create then
    return create_source_path(ctx), ctx, true
  end
  return nil, ctx, false
end

local function render_path_for(source)
  return stem(source) .. "." .. render_ext()
end

local function ensure_blank_source(source)
  if readable(source) then
    return false
  end
  vim.fn.mkdir(vim.fn.fnamemodify(source, ":h"), "p")
  if vim.fn.writefile({ BLANK_SOURCE }, source) ~= 0 then
    notify("could not create " .. vim.fn.fnamemodify(source, ":."), vim.log.levels.ERROR)
    return false
  end
  return true
end

local function ensure_svg_file(path)
  if readable(path) then
    return false
  end
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  if vim.fn.writefile(vim.split(BLANK_SVG, "\n"), path) ~= 0 then
    notify("could not create " .. vim.fn.fnamemodify(path, ":."), vim.log.levels.ERROR)
    return false
  end
  return true
end

local function substitute(arg, source, render)
  return (arg:gsub("%$source", function()
    return source
  end):gsub("%$render", function()
    return render
  end))
end

local function default_render_command()
  if vim.fn.executable("excalidraw") == 1 then
    return { "excalidraw", "render", "$source", "--out", "$render" }
  end
  if vim.fn.executable("excalidraw-export") == 1 then
    return { "excalidraw-export", "$source", "-o", "$render" }
  end
  return nil
end

local function run_render(source, render, opts)
  opts = opts or {}
  local command = config().drawing_render_command
  if not command then
    command = default_render_command()
  end
  if not command then
    return false, "no drawing render command (install @excalidraw/cli or set drawing_render_command)"
  end

  vim.fn.mkdir(vim.fn.fnamemodify(render, ":h"), "p")
  if type(command) == "function" then
    local ok, result = pcall(command, source, render)
    if not ok then
      return false, tostring(result)
    end
    if result == false then
      return false, "render command returned false"
    end
  else
    if type(command) == "string" then
      command = vim.split(command, "%s+", { trimempty = true })
    end
    local args = {}
    for _, arg in ipairs(command) do
      args[#args + 1] = substitute(arg, source, render)
    end
    local ok, obj = pcall(vim.system, args, { text = false, timeout = 30000 })
    if not ok then
      return false, tostring(obj)
    end
    local result = obj:wait()
    if result.code ~= 0 then
      return false, (result.stderr or result.stdout or "render failed")
    end
  end

  if not readable(render) or vim.fn.getfsize(render) <= 0 then
    return false, "render command did not write the image"
  end
  if not opts.silent then
    notify("rendered " .. vim.fn.fnamemodify(render, ":."))
  end
  return true
end

local function render_stale(source, render)
  if not readable(source) then
    return false
  end
  local source_time = vim.fn.getftime(source)
  local render_time = readable(render) and vim.fn.getftime(render) or 0
  return source_time > 0 and (render_time == 0 or source_time > render_time)
end

local function ensure_source_render(source, opts)
  opts = opts or {}
  if not readable(source) then
    return nil
  end
  local render = render_path_for(source)
  if not render_stale(source, render) then
    return readable(render) and render or nil
  end
  if not opts.force and not config().drawing_auto_render then
    return readable(render) and render or nil
  end

  local source_time = vim.fn.getftime(source)
  local cached = render_cache[source]
  if
    not opts.force
    and cached
    and cached.source_time == source_time
    and (vim.uv.now() - cached.time) < 10000
  then
    return readable(render) and render or nil
  end

  local ok = run_render(source, render, { silent = opts.silent ~= false })
  render_cache[source] = {
    source_time = source_time,
    time = vim.uv.now(),
    ok = ok,
  }
  if ok then
    return render
  end
  return readable(render) and render or nil
end

---Auto-render a stale drawing when its image is resolved.
---@param document_path string
---@param target string image target (e.g. draw.png)
---@return string|nil render path
function M.ensure_render(document_path, target)
  if is_svg_target(target) then
    return svg_path(document_path, target, false)
  end
  if not config().drawing_auto_render then
    return nil
  end
  local source = find_source(document_path, target, false)
  if not source then
    return nil
  end
  return ensure_source_render(source, { silent = true })
end

---Resolve the source/render paths for a target without opening anything.
---@param document_path string
---@param target string
---@param create boolean|nil
---@return table
function M.paths(document_path, target, create)
  if is_svg_target(target) then
    local path, ctx, created = svg_path(document_path, target, create == true)
    return {
      source = path,
      render = path,
      svg = true,
      context = ctx,
      created = created,
    }
  end
  local source, ctx, created = find_source(document_path, target, create == true)
  return {
    source = source,
    render = source and render_path_for(source) or nil,
    context = ctx,
    created = created,
  }
end

---Launch/focus Excalidraw Desktop and put the source path on the clipboard.
---Excalidraw Desktop has no CLI file argument; its Ctrl+O dialog is the only
---way to open a file. This avoids WM automation entirely.
---@param source string
---@return boolean
function M.excalidraw_desktop(source)
  local ok, job = pcall(vim.fn.jobstart, { "excalidraw-desktop" }, { detach = true })
  if not ok or job <= 0 then
    notify("could not launch excalidraw-desktop: " .. tostring(job), vim.log.levels.ERROR)
    return false
  end
  pcall(vim.fn.setreg, "+", source)
  pcall(vim.fn.setreg, "*", source)
  notify(
    "Excalidraw Desktop opened. Press Ctrl+O, then Ctrl+L and paste the copied path; Ctrl+S saves:\n"
      .. source
  )
  return true
end

local function open_source(source)
  local opener = config().drawing_opener
  if type(opener) == "function" then
    local ok, result = pcall(opener, source)
    if not ok or result == false then
      notify("drawing opener failed: " .. tostring(result), vim.log.levels.ERROR)
      return false
    end
    return true
  end

  if opener ~= nil then
    local cmd = opener
    if type(cmd) == "string" then
      cmd = vim.split(cmd, "%s+", { trimempty = true })
    end
    local args, used = {}, false
    for _, arg in ipairs(cmd) do
      if type(arg) == "string" and arg:find("$source", 1, true) then
        args[#args + 1] = substitute(arg, source, "")
        used = true
      else
        args[#args + 1] = arg
      end
    end
    if not used then
      args[#args + 1] = source
    end
    local ok, job = pcall(vim.fn.jobstart, args, { detach = true })
    if not ok or job <= 0 then
      notify("could not open drawing: " .. tostring(job), vim.log.levels.ERROR)
      return false
    end
    return true
  end

  if vim.fn.executable("excalidraw-edit") == 1 then
    local ok, job = pcall(vim.fn.jobstart, { "excalidraw-edit", source }, { detach = true })
    if not ok or job <= 0 then
      notify("could not launch excalidraw-edit: " .. tostring(job), vim.log.levels.ERROR)
      return false
    end
    return true
  end

  if vim.fn.executable("excalidraw-desktop") == 1 then
    return M.excalidraw_desktop(source)
  end

  local ok, cmd, err = pcall(vim.ui.open, source)
  if not ok or not cmd then
    notify(("could not open %s: %s"):format(source, err or "no file handler"), vim.log.levels.WARN)
    return false
  end
  return true
end

local function open_svg_source(source)
  local opener = config().drawing_svg_opener
  if opener == nil and vim.fn.executable("excalidraw-svg-editor") == 1 then
    opener = { "excalidraw-svg-editor", "$source", "--rtsave" }
  end

  if type(opener) == "function" then
    local ok, result = pcall(opener, source)
    if not ok or result == false then
      notify("SVG drawing opener failed: " .. tostring(result), vim.log.levels.ERROR)
      return false
    end
    return true
  end

  if opener ~= nil then
    local cmd = opener
    if type(cmd) == "string" then
      cmd = vim.split(cmd, "%s+", { trimempty = true })
    end
    local args, used = {}, false
    for _, arg in ipairs(cmd) do
      if type(arg) == "string" and arg:find("$source", 1, true) then
        args[#args + 1] = substitute(arg, source, "")
        used = true
      else
        args[#args + 1] = arg
      end
    end
    if not used then
      args[#args + 1] = source
    end
    local ok, job = pcall(vim.fn.jobstart, args, { detach = true })
    if not ok or job <= 0 then
      notify("could not open SVG drawing: " .. tostring(job), vim.log.levels.ERROR)
      return false
    end
    return true
  end

  local ok, cmd, err = pcall(vim.ui.open, source)
  if not ok or not cmd then
    notify(("could not open %s: %s"):format(source, err or "no SVG editor"), vim.log.levels.WARN)
    return false
  end
  return true
end

---Open or create a single-file Excalidraw SVG drawing.
---@param document string
---@param target string
---@param opts table|nil
---@return string|nil path
function M.open_svg(document, target, opts)
  opts = opts or {}
  local path, _, created = svg_path(document, target, true)
  if not path then
    notify("could not resolve an SVG drawing for " .. target, vim.log.levels.WARN)
    return nil
  end
  local wrote = ensure_svg_file(path)
  if not readable(path) then
    return nil
  end
  active = {
    document = document,
    target = target,
    source = path,
    render = path,
    svg = true,
  }
  if not open_svg_source(path) then
    return nil
  end
  if created or wrote then
    notify("created SVG drawing " .. vim.fn.fnamemodify(path, ":."))
  else
    notify("opened SVG drawing " .. vim.fn.fnamemodify(path, ":."))
  end
  return path
end

---Open or create the source for the drawing under the cursor.
---@param opts table|nil { name?, bufnr?, prompt? }
---@return string|nil source
function M.open(opts)
  opts = opts or {}
  local target = M.target(opts)

  if not target and opts.prompt ~= false then
    vim.ui.input({ prompt = "Drawing name (e.g. draw.svg): " }, function(input)
      if input and vim.trim(input) ~= "" then
        M.open({ name = vim.trim(input), bufnr = opts.bufnr, prompt = false })
      end
    end)
    return nil
  end
  if not target then
    return nil
  end

  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local document = vim.api.nvim_buf_get_name(bufnr)
  if document == "" then
    notify("current buffer has no file", vim.log.levels.WARN)
    return nil
  end
  if is_svg_target(target) then
    return M.open_svg(document, target, opts)
  end
  local source, _, created = find_source(document, target, true)
  if not source then
    notify("could not resolve a drawing source for " .. target, vim.log.levels.WARN)
    return nil
  end
  local wrote = ensure_blank_source(source)
  if not readable(source) then
    return nil
  end
  active = {
    document = document,
    target = target,
    source = source,
    render = render_path_for(source),
  }
  if not open_source(source) then
    return nil
  end
  if created or wrote then
    notify("created drawing " .. vim.fn.fnamemodify(source, ":."))
  else
    notify("opened drawing " .. vim.fn.fnamemodify(source, ":."))
  end
  return source
end

---Force-render the drawing under the cursor (or `opts.name`).
---@param opts table|nil { name?, bufnr? }
---@return string|nil render
function M.render(opts)
  opts = opts or {}
  local target = M.target(opts)
  if not target then
    notify("no drawing link under the cursor", vim.log.levels.WARN)
    return nil
  end
  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local document = vim.api.nvim_buf_get_name(bufnr)
  if document == "" then
    notify("current buffer has no file", vim.log.levels.WARN)
    return nil
  end
  if is_svg_target(target) then
    local path = svg_path(document, target, false)
    if path then
      notify("SVG drawing is already the render: " .. vim.fn.fnamemodify(path, ":."))
      return path
    end
    notify("no SVG drawing for " .. target, vim.log.levels.WARN)
    return nil
  end
  local source = find_source(document, target, false)
  if not source then
    notify("no drawing source for " .. target, vim.log.levels.WARN)
    return nil
  end
  local render = render_path_for(source)
  active = {
    document = document,
    target = target,
    source = source,
    render = render,
  }
  local ok, err = run_render(source, render, { silent = false, force = true })
  if not ok then
    notify(tostring(err), vim.log.levels.WARN)
    return nil
  end
  vim.schedule(function()
    pcall(vim.cmd, "silent! redraw!")
  end)
  return render
end

---Render the active drawing when Neovim regains focus (after browser editing).
function M.setup()
  if augroup then
    return
  end
  augroup = vim.api.nvim_create_augroup("NoteManagerDrawings", { clear = true })
  vim.api.nvim_create_autocmd("FocusGained", {
    group = augroup,
    callback = function()
      if not active or not config().drawing_render_on_focus then
        return
      end
      if active.svg then
        vim.schedule(function()
          pcall(vim.cmd, "silent! redraw!")
        end)
        return
      end
      if not config().drawing_auto_render or not readable(active.source) then
        return
      end
      local rendered = ensure_source_render(active.source, { silent = true })
      if rendered then
        vim.schedule(function()
          pcall(vim.cmd, "silent! redraw!")
        end)
      end
    end,
  })
end

return M

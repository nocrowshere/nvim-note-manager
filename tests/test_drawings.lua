local T = _G.NMTEST
local config = require("note-manager.config")
local drawings = require("note-manager.drawings")
local images = require("note-manager.images")
local links = require("note-manager.links")

local function tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

local function write(dir, rel, lines)
  vim.fn.writefile(lines, dir .. "/" .. rel)
end

local function cleanup(dir)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

local function with_config(opts, fn)
  local c = config.get()
  local saved = {}
  for k in pairs(opts) do
    saved[k] = c[k]
  end
  for k, v in pairs(opts) do
    c[k] = v
  end
  local ok, err = pcall(fn)
  for k, v in pairs(saved) do
    c[k] = v
  end
  if not ok then
    error(err)
  end
end

T.test("registers the drawing commands", function()
  T.eq(vim.fn.exists(":NoteDrawingOpen"), 2)
  T.eq(vim.fn.exists(":NoteDrawingRender"), 2)
end)

T.test("desktop opener launches the app and copies the path", function()
  local old_jobstart, old_setreg = vim.fn.jobstart, vim.fn.setreg
  local jobs, regs = {}, {}
  vim.fn.jobstart = function(cmd)
    jobs[#jobs + 1] = cmd
    return 42
  end
  vim.fn.setreg = function(name, value)
    regs[name] = value
  end
  local ok = drawings.excalidraw_desktop("/tmp/draw.excalidraw")
  vim.fn.jobstart = old_jobstart
  vim.fn.setreg = old_setreg
  T.truthy(ok)
  T.eq(jobs[1][1], "excalidraw-desktop")
  T.eq(regs["+"], "/tmp/draw.excalidraw")
  T.eq(regs["*"], "/tmp/draw.excalidraw")
end)

T.test("opens and renders single-file Excalidraw SVG drawings", function()
  local dir = tmpdir()
  local note = dir .. "/Note.md"
  local svg = dir .. "/Drawings/draw.excalidraw.svg"
  write(dir, "Note.md", { "# Note", "![[draw.excalidraw.svg]]" })
  local opened
  with_config({
    drawing_dir = "Drawings",
    drawing_svg_exts = { "excalidraw.svg" },
    drawing_svg_opener = function(path)
      opened = path
      return true
    end,
    image_opener = function(path)
      T.eq(path, svg)
      return true
    end,
  }, function()
    vim.cmd("edit " .. vim.fn.fnameescape(note))
    vim.api.nvim_win_set_cursor(0, { 2, 2 })
    local source = drawings.open()
    T.eq(source, svg)
    T.eq(opened, svg)
    T.truthy(vim.fn.filereadable(svg) == 1, "blank SVG created")
    T.truthy(table.concat(vim.fn.readfile(svg), "\n"):find("<svg", 1, true))
    T.eq(vim.fn.filereadable(dir .. "/Drawings/draw/draw.excalidraw"), 0, "no source-mode file")

    T.eq(images.resolve(note, "draw.excalidraw.svg", nil), svg)
    links.follow({ target = "draw.excalidraw.svg" })
  end)
  cleanup(dir)
end)

T.test("opens plain SVG drawings with the SVG editor", function()
  local dir = tmpdir()
  local note = dir .. "/Note.md"
  local svg = dir .. "/Assets/pravo-horo.svg"
  write(dir, "Note.md", { "# Note", "[[pravo-horo.svg]]" })
  vim.fn.mkdir(dir .. "/Assets", "p")
  write(dir, "Assets/pravo-horo.svg", { '<svg xmlns="http://www.w3.org/2000/svg"></svg>' })
  local opened
  with_config({
    drawing_dir = "Drawings",
    drawing_svg_opener = function(path)
      opened = path
      return true
    end,
    image_opener = function(path)
      T.eq(path, svg)
      return true
    end,
  }, function()
    vim.cmd("edit " .. vim.fn.fnameescape(note))
    vim.api.nvim_win_set_cursor(0, { 2, 2 })
    local source = drawings.open()
    T.eq(source, svg)
    T.eq(opened, svg)
    T.truthy(drawings.paths(note, "pravo-horo.svg", true).svg)
    T.eq(vim.fn.filereadable(dir .. "/pravo-horo.excalidraw"), 0, "no source-mode file")
    T.eq(vim.fn.filereadable(dir .. "/Drawings/pravo-horo.excalidraw"), 0, "no Drawings source")

    T.eq(images.resolve(note, "pravo-horo.svg", nil), svg)
    links.follow({ target = "pravo-horo.svg" })
  end)
  cleanup(dir)
end)

T.test("opens or creates a drawing source", function()
  local dir = tmpdir()
  local note = dir .. "/Note.md"
  write(dir, "Note.md", { "# Note", "[[draw.png]]" })
  local opened
  with_config({
    drawing_dir = "Drawings",
    drawing_source_exts = { "excalidraw" },
    drawing_render_ext = "png",
    drawing_auto_render = true,
    drawing_render_on_focus = false,
    drawing_opener = function(path)
      opened = path
      return true
    end,
  }, function()
    vim.cmd("edit " .. vim.fn.fnameescape(note))
    vim.api.nvim_win_set_cursor(0, { 2, 2 })
    local source = drawings.open()
    T.eq(source, dir .. "/Drawings/draw/draw.excalidraw")
    T.eq(opened, source)
    T.truthy(vim.fn.filereadable(source) == 1, "blank source created")
    local content = table.concat(vim.fn.readfile(source), "\n")
    T.truthy(content:find('"type":"excalidraw"', 1, true), "valid Excalidraw JSON")

    vim.fn.writefile({ '{"existing":true}' }, source)
    drawings.open()
    T.eq(
      table.concat(vim.fn.readfile(source), "\n"),
      '{"existing":true}',
      "existing source is not overwritten"
    )
  end)
  cleanup(dir)
end)

T.test("auto-renders embeds and opens the rendered PNG", function()
  local dir = tmpdir()
  local note = dir .. "/Note.md"
  local source = dir .. "/Drawings/draw/draw.excalidraw"
  local render = dir .. "/Drawings/draw/draw.png"
  write(dir, "Note.md", { "# Note", "![[draw.png]]" })
  vim.fn.mkdir(dir .. "/Drawings/draw", "p")
  write(dir, "Drawings/draw/draw.excalidraw", { '{"type":"excalidraw","elements":[]}' })
  local count = 0
  local opened
  with_config({
    drawing_dir = "Drawings",
    drawing_source_exts = { "excalidraw" },
    drawing_render_ext = "png",
    drawing_auto_render = true,
    drawing_render_on_focus = false,
    image_opener = function(path)
      opened = path
      return true
    end,
    drawing_render_command = function(src, out)
      count = count + 1
      vim.fn.writefile({ "rendered" }, out)
      local t = vim.fn.getftime(src)
      if t > 0 then
        pcall(vim.uv.fs_utime, out, t + 1, t + 1)
      end
      return true
    end,
  }, function()
    local got = images.resolve(note, "draw.png", nil)
    T.eq(got, render)
    T.truthy(vim.fn.filereadable(render) == 1, "render written")
    T.eq(count, 1)

    images.resolve(note, "draw.png", nil)
    T.eq(count, 1, "fresh render is not repeated")

    local t = os.time() + 10
    pcall(vim.uv.fs_utime, source, t, t)
    images.resolve(note, "draw.png", nil)
    T.eq(count, 2, "stale source is re-rendered")

    vim.cmd("edit " .. vim.fn.fnameescape(note))
    vim.api.nvim_win_set_cursor(0, { 2, 2 })
    links.follow({ target = "draw.png" })
    T.eq(opened, render, "plain link opens the PNG, not the source")
  end)
  cleanup(dir)
end)
